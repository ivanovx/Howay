#!/usr/bin/env bash
# Stage 1 skeleton: Phoenix project + mail core (clearances, topics, messages,
# attachments, ingest pipeline, parser/storage behaviours, tests).
#
# Prerequisites: Elixir/OTP, Hex, the Phoenix generator
#   mix local.hex --force && mix archive.install hex phx_new
#
# Usage: ./bootstrap.sh [app_name]     (default: postbox, rename freely)
set -euo pipefail

APP="${1:-postbox}"
MOD="$(echo "$APP" | awk -F_ '{for (i = 1; i <= NF; i++) printf "%s%s", toupper(substr($i,1,1)), substr($i,2)}')"

command -v mix >/dev/null || { echo "mix not found: install Elixir first" >&2; exit 1; }
mix help phx.new >/dev/null 2>&1 || { echo "Install the generator: mix archive.install hex phx_new" >&2; exit 1; }
[ -e "$APP" ] && { echo "$APP already exists" >&2; exit 1; }

# ---------------------------------------------------------------- project ---
mix phx.new "$APP" --no-mailer --binary-id < <(yes n)
cd "$APP"

perl -0pi -e 's/(defp deps do\s*\[)/$1\n      {:gen_smtp, "~> 1.2"},\n      {:ex_aws, "~> 2.5"},\n      {:ex_aws_s3, "~> 2.5"},\n      {:hackney, "~> 1.20"},\n      {:sweet_xml, "~> 0.7"},/' mix.exs
mix deps.get

mix phx.gen.auth Accounts User users < <(yes)
mix deps.get

write() {
  mkdir -p "$(dirname "$1")"
  sed -e "s/__MOD__/$MOD/g" -e "s/__APP__/$APP/g" > "$1"
}

# ------------------------------------------------------ supervision tree ---
# Registry + DynamicSupervisor for the per-user mailbox processes
MOD="$MOD" perl -0pi -e 's/(\{Phoenix\.PubSub, name: [A-Za-z.]+\},)/$1\n      {Registry, keys: :unique, name: $ENV{MOD}.Mail.Registry},\n      {DynamicSupervisor, name: $ENV{MOD}.Mail.MailboxSupervisor, strategy: :one_for_one},/' "lib/$APP/application.ex"
grep -q "Mail.MailboxSupervisor" "lib/$APP/application.ex" || {
  echo "Could not patch lib/$APP/application.ex: add the Registry and DynamicSupervisor children by hand" >&2
  exit 1
}

# ------------------------------------------------------------- migration ---
sleep 1
TS="$(date -u +%Y%m%d%H%M%S)"
write "priv/repo/migrations/${TS}_create_mail_core.exs" <<'EOF'
defmodule __MOD__.Repo.Migrations.CreateMailCore do
  use Ecto.Migration

  def change do
    create table(:clearances, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :sender, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :stream, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:clearances, [:user_id, :sender])

    create table(:topics, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :subject, :text, null: false
      add :stream, :string, null: false, default: "imbox"
      add :state, :string, null: false, default: "active"
      add :last_activity_at, :utc_datetime_usec, null: false
      timestamps(type: :utc_datetime)
    end

    create index(:topics, [:user_id, :stream, :state, :last_activity_at])

    create table(:messages, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      # NULL topic_id = held in the Screener until the sender is approved
      add :topic_id, references(:topics, type: :binary_id, on_delete: :delete_all)
      add :message_id, :string
      add :in_reply_to, :string
      add :refs, {:array, :string}, null: false, default: []
      add :from_address, :string, null: false
      add :to_addresses, {:array, :string}, null: false, default: []
      add :subject, :text
      add :date_header, :string
      add :raw_key, :string, null: false
      add :raw_sha256, :string, null: false
      # TODO(encryption): plaintext until the key model is decided
      add :body_text, :text
      add :body_html, :text
      timestamps(type: :utc_datetime)
    end

    create index(:messages, [:topic_id])
    create index(:messages, [:user_id, :message_id])
    create index(:messages, [:user_id, :from_address])

    create table(:attachments, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :message_id, references(:messages, type: :binary_id, on_delete: :delete_all), null: false
      add :filename, :string
      add :content_type, :string
      add :size, :bigint
      add :s3_key, :string, null: false
      add :sha256, :string, null: false
      timestamps(type: :utc_datetime)
    end

    create index(:attachments, [:message_id])
    create index(:attachments, [:sha256])
  end
end
EOF

# --------------------------------------------------------------- schemas ---
write "lib/$APP/mail/clearance.ex" <<'EOF'
defmodule __MOD__.Mail.Clearance do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "clearances" do
    field :sender, :string
    field :status, Ecto.Enum, values: [:pending, :approved, :blocked], default: :pending
    field :stream, Ecto.Enum, values: [:imbox, :feed, :paper_trail]
    belongs_to :user, __MOD__.Accounts.User
    timestamps(type: :utc_datetime)
  end
end
EOF

write "lib/$APP/mail/topic.ex" <<'EOF'
defmodule __MOD__.Mail.Topic do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "topics" do
    field :subject, :string
    field :stream, Ecto.Enum, values: [:imbox, :feed, :paper_trail], default: :imbox
    field :state, Ecto.Enum, values: [:active, :reply_later, :set_aside], default: :active
    field :last_activity_at, :utc_datetime_usec
    belongs_to :user, __MOD__.Accounts.User
    has_many :messages, __MOD__.Mail.Message
    timestamps(type: :utc_datetime)
  end
end
EOF

write "lib/$APP/mail/message.ex" <<'EOF'
defmodule __MOD__.Mail.Message do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "messages" do
    field :message_id, :string
    field :in_reply_to, :string
    field :refs, {:array, :string}, default: []
    field :from_address, :string
    field :to_addresses, {:array, :string}, default: []
    field :subject, :string
    field :date_header, :string
    field :raw_key, :string
    field :raw_sha256, :string
    field :body_text, :string
    field :body_html, :string
    belongs_to :user, __MOD__.Accounts.User
    belongs_to :topic, __MOD__.Mail.Topic
    has_many :attachments, __MOD__.Mail.Attachment
    timestamps(type: :utc_datetime)
  end
end
EOF

write "lib/$APP/mail/attachment.ex" <<'EOF'
defmodule __MOD__.Mail.Attachment do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "attachments" do
    field :filename, :string
    field :content_type, :string
    field :size, :integer
    field :s3_key, :string
    field :sha256, :string
    belongs_to :message, __MOD__.Mail.Message
    timestamps(type: :utc_datetime)
  end
end
EOF

# ----------------------------------------------------- parser (behaviour) ---
write "lib/$APP/mail/parser.ex" <<'EOF'
defmodule __MOD__.Mail.Parser do
  @moduledoc """
  Parsing boundary. The Elixir implementation below is a stand-in; the Rust
  NIF (or a separate parser process) becomes a second implementation of this
  behaviour, selected with `config :__APP__, :mail_parser, Module`.
  """

  @type parsed :: %{
          from: String.t(),
          to: [String.t()],
          subject: String.t() | nil,
          message_id: String.t() | nil,
          in_reply_to: String.t() | nil,
          refs: [String.t()],
          date: String.t() | nil,
          text: String.t() | nil,
          html: String.t() | nil
        }

  @callback parse(raw_eml :: binary()) :: {:ok, parsed()} | {:error, term()}
end
EOF

write "lib/$APP/mail/parser/basic.ex" <<'EOF'
defmodule __MOD__.Mail.Parser.Basic do
  @moduledoc """
  Stand-in parser on top of gen_smtp's `:mimemail`. Extracts headers and the
  first text/plain and text/html parts. No attachments, no encoded-word
  decoding, no sanitizing: that is the job of the Rust engine.
  """
  @behaviour __MOD__.Mail.Parser

  @impl true
  def parse(raw) when is_binary(raw) do
    {_type, _subtype, headers, _params, _body} = part = :mimemail.decode(raw)
    h = Map.new(headers, fn {k, v} -> {String.downcase(to_string(k)), to_string(v)} end)

    case address(h["from"]) do
      nil ->
        {:error, :no_from}

      from ->
        {text, html} = bodies(part, {nil, nil})

        {:ok,
         %{
           from: from,
           to: addresses(h["to"]),
           subject: h["subject"],
           message_id: h["message-id"] |> ids() |> List.first(),
           in_reply_to: h["in-reply-to"] |> ids() |> List.first(),
           refs: ids(h["references"]),
           date: h["date"],
           text: text,
           html: html
         }}
    end
  rescue
    e -> {:error, e}
  end

  defp bodies({"text", "plain", _h, _p, body}, {nil, html}) when is_binary(body), do: {body, html}
  defp bodies({"text", "html", _h, _p, body}, {text, nil}) when is_binary(body), do: {text, body}
  defp bodies({_t, _s, _h, _p, parts}, acc) when is_list(parts), do: Enum.reduce(parts, acc, &bodies/2)
  defp bodies(_other, acc), do: acc

  defp address(nil), do: nil

  defp address(value) do
    case Regex.run(~r/<([^<>\s]+@[^<>\s]+)>/, value) || Regex.run(~r/([^\s<>",;]+@[^\s<>",;]+)/, value) do
      [_, addr] -> String.downcase(addr)
      _ -> nil
    end
  end

  defp addresses(nil), do: []

  defp addresses(value) do
    ~r/[^\s<>",;]+@[^\s<>",;]+/
    |> Regex.scan(value)
    |> List.flatten()
    |> Enum.map(&String.downcase/1)
    |> Enum.uniq()
  end

  defp ids(nil), do: []
  defp ids(value), do: ~r/<[^<>\s]+>/ |> Regex.scan(value) |> List.flatten()
end
EOF

# ------------------------------------------------------ storage (raw .eml) ---
write "lib/$APP/storage.ex" <<'EOF'
defmodule __MOD__.Storage do
  @moduledoc "Blob storage for raw .eml files and attachments."
  @callback put(key :: String.t(), data :: binary()) :: :ok | {:error, term()}
  @callback get(key :: String.t()) :: {:ok, binary()} | {:error, term()}
end
EOF

write "lib/$APP/storage/local.ex" <<'EOF'
defmodule __MOD__.Storage.Local do
  @moduledoc "Disk-backed storage for dev and tests."
  @behaviour __MOD__.Storage

  @impl true
  def put(key, data) do
    path = path(key)

    with :ok <- File.mkdir_p(Path.dirname(path)) do
      File.write(path, data)
    end
  end

  @impl true
  def get(key), do: File.read(path(key))

  defp path(key), do: Path.join(Application.get_env(:__APP__, :storage_dir, "priv/storage"), key)
end
EOF

write "lib/$APP/storage/s3.ex" <<'EOF'
defmodule __MOD__.Storage.S3 do
  @moduledoc "S3 / MinIO storage via ExAws. Enable with `config :__APP__, :storage, #{inspect(__MODULE__)}`."
  @behaviour __MOD__.Storage

  @impl true
  def put(key, data) do
    case bucket() |> ExAws.S3.put_object(key, data) |> ExAws.request() do
      {:ok, _} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def get(key) do
    case bucket() |> ExAws.S3.get_object(key) |> ExAws.request() do
      {:ok, %{body: body}} -> {:ok, body}
      {:error, reason} -> {:error, reason}
    end
  end

  defp bucket, do: Application.fetch_env!(:__APP__, :s3_bucket)
end
EOF

# ------------------------------------------------------ mailbox process ---
write "lib/$APP/mail/mailbox.ex" <<'EOF'
defmodule __MOD__.Mail.Mailbox do
  @moduledoc """
  One process per user. Every write to a user's mail (ingest, approve, block)
  goes through it, so threading and screening decisions for that user are
  serialised, while different users run fully in parallel.

  Started on demand under `__MOD__.Mail.MailboxSupervisor`, registered in
  `__MOD__.Mail.Registry`, and stops itself after being idle.

  The Registry is node-local. Cluster-wide uniqueness (Horde, :global or :pg)
  is a later step; callers only use `call/2`, so nothing else changes then.
  """
  use GenServer, restart: :transient
  require Logger

  alias __MOD__.Mail

  @idle_timeout :timer.minutes(5)
  @call_timeout :timer.seconds(30)

  def start_link(user_id), do: GenServer.start_link(__MODULE__, user_id, name: via(user_id))

  def call(user_id, request, retries \\ 1) do
    ensure_started(user_id)
    GenServer.call(via(user_id), request, @call_timeout)
  catch
    :exit, {reason, _} when reason in [:noproc, :normal] and retries > 0 ->
      call(user_id, request, retries - 1)
  end

  defp ensure_started(user_id) do
    case Registry.lookup(__MOD__.Mail.Registry, user_id) do
      [{_pid, _}] ->
        :ok

      [] ->
        case DynamicSupervisor.start_child(__MOD__.Mail.MailboxSupervisor, {__MODULE__, user_id}) do
          {:ok, _pid} -> :ok
          {:error, {:already_started, _pid}} -> :ok
        end
    end
  end

  defp via(user_id), do: {:via, Registry, {__MOD__.Mail.Registry, user_id}}

  @impl true
  def init(user_id), do: {:ok, user_id, @idle_timeout}

  @impl true
  def handle_call(request, _from, user_id) do
    reply =
      try do
        dispatch(request)
      rescue
        e ->
          Logger.error("mailbox #{user_id}: " <> Exception.format(:error, e, __STACKTRACE__))
          {:error, e}
      end

    {:reply, reply, user_id, @idle_timeout}
  end

  @impl true
  def handle_info(:timeout, user_id), do: {:stop, :normal, user_id}

  defp dispatch({:ingest, user, raw, opts}), do: Mail.do_ingest(user, raw, opts)
  defp dispatch({:approve_sender, user, sender, stream}), do: Mail.do_approve_sender(user, sender, stream)
  defp dispatch({:block_sender, user, sender}), do: Mail.do_block_sender(user, sender)
end
EOF

# --------------------------------------------------------- mail context ---
write "lib/$APP/mail.ex" <<'EOF'
defmodule __MOD__.Mail do
  @moduledoc """
  Mail pipeline: parse -> screen -> thread -> store -> broadcast.

  `ingest/3` is the single entry point. The SMTP edge and the tests both call
  it, so the web UI can be built on real data before SMTP exists.

  Writes (ingest, approve, block) are serialised per user through
  `Mail.Mailbox`; reads are plain queries.

  Returns `{:ok, :delivered | :held | :dropped, message | nil}`.
  """
  import Ecto.Query

  alias __MOD__.Repo
  alias __MOD__.Mail.{Clearance, Mailbox, Message, Topic}

  @streams [:imbox, :feed, :paper_trail]

  ## Ingest

  @doc """
  Options: `authenticated: boolean` (default true). Pass false when SPF/DKIM/DMARC
  did not verify; mail from an approved sender is then held in the Screener
  instead of being trusted on the `From` header alone.
  """
  def ingest(user, raw_eml, opts \\ []) when is_binary(raw_eml) do
    Mailbox.call(user.id, {:ingest, user, raw_eml, opts})
  end

  @doc false
  def do_ingest(user, raw_eml, opts) do
    authenticated? = Keyword.get(opts, :authenticated, true)

    with {:ok, parsed} <- parser().parse(raw_eml) do
      clearance = get_clearance(user, parsed.from)

      cond do
        clearance && clearance.status == :blocked ->
          {:ok, :dropped, nil}

        clearance && clearance.status == :approved && authenticated? ->
          deliver(user, parsed, raw_eml, clearance.stream || :imbox)

        true ->
          hold(user, parsed, raw_eml)
      end
    end
  end

  defp deliver(user, parsed, raw, stream) do
    raw_ref = store_raw!(user, raw)

    Repo.transaction(fn ->
      topic_id = find_or_create_topic(user, parsed, stream)
      insert_message!(user, topic_id, parsed, raw_ref)
    end)
    |> notify(user, :delivered)
  end

  defp hold(user, parsed, raw) do
    raw_ref = store_raw!(user, raw)

    Repo.transaction(fn ->
      Repo.insert!(%Clearance{user_id: user.id, sender: parsed.from, status: :pending},
        on_conflict: :nothing,
        conflict_target: [:user_id, :sender]
      )

      insert_message!(user, nil, parsed, raw_ref)
    end)
    |> notify(user, :held)
  end

  ## Screener

  def get_clearance(user, sender), do: Repo.get_by(Clearance, user_id: user.id, sender: sender)

  @doc "Senders with held mail, newest first."
  def list_screener(user) do
    from(m in Message,
      where: m.user_id == ^user.id and is_nil(m.topic_id),
      group_by: m.from_address,
      order_by: [desc: max(m.inserted_at)],
      select: %{sender: m.from_address, count: count(m.id), last_at: max(m.inserted_at)}
    )
    |> Repo.all()
  end

  def approve_sender(user, sender, stream) when stream in @streams do
    Mailbox.call(user.id, {:approve_sender, user, sender, stream})
  end

  @doc false
  def do_approve_sender(user, sender, stream) do
    sender = String.downcase(sender)

    Repo.transaction(fn ->
      upsert_clearance!(user, sender, :approved, stream)

      held =
        from(m in Message,
          where: m.user_id == ^user.id and m.from_address == ^sender and is_nil(m.topic_id),
          order_by: [asc: m.inserted_at]
        )
        |> Repo.all()

      Enum.each(held, fn m ->
        topic_id = find_or_create_topic(user, m, stream)
        m |> Ecto.Changeset.change(topic_id: topic_id) |> Repo.update!()
      end)

      length(held)
    end)
    |> case do
      {:ok, n} ->
        broadcast(user, {:mail, :approved, sender})
        {:ok, n}

      error ->
        error
    end
  end

  def block_sender(user, sender) do
    Mailbox.call(user.id, {:block_sender, user, sender})
  end

  @doc false
  def do_block_sender(user, sender) do
    sender = String.downcase(sender)

    Repo.transaction(fn ->
      upsert_clearance!(user, sender, :blocked, nil)

      from(m in Message,
        where: m.user_id == ^user.id and m.from_address == ^sender and is_nil(m.topic_id)
      )
      |> Repo.delete_all()
    end)
  end

  defp upsert_clearance!(user, sender, status, stream) do
    Repo.insert!(
      %Clearance{user_id: user.id, sender: sender, status: status, stream: stream},
      on_conflict: {:replace, [:status, :stream, :updated_at]},
      conflict_target: [:user_id, :sender]
    )
  end

  ## Streams and topics

  def list_topics(user, stream) when stream in @streams do
    from(t in Topic,
      where: t.user_id == ^user.id and t.stream == ^stream and t.state == ^:active,
      order_by: [desc: t.last_activity_at]
    )
    |> Repo.all()
  end

  def list_messages(topic) do
    from(m in Message, where: m.topic_id == ^topic.id, order_by: [asc: m.inserted_at])
    |> Repo.all()
  end

  ## Threading: by In-Reply-To / References. Accepts a Message or a map with
  ## :in_reply_to, :refs and :subject.

  defp find_or_create_topic(user, parsed, stream) do
    now = DateTime.utc_now()

    topic_id =
      find_thread(user, parsed) ||
        Repo.insert!(%Topic{
          user_id: user.id,
          subject: parsed.subject || "(no subject)",
          stream: stream,
          last_activity_at: now
        }).id

    Repo.update_all(from(t in Topic, where: t.id == ^topic_id), set: [last_activity_at: now])
    topic_id
  end

  defp find_thread(user, parsed) do
    ids = Enum.reject([parsed.in_reply_to | parsed.refs], &is_nil/1)

    if ids != [] do
      Repo.one(
        from m in Message,
          where: m.user_id == ^user.id and m.message_id in ^ids and not is_nil(m.topic_id),
          order_by: [desc: m.inserted_at],
          limit: 1,
          select: m.topic_id
      )
    end
  end

  ## Storage

  # TODO(encryption): the raw payload is stored as-is; envelope encryption
  # (per-user data key) belongs here once the key model is decided.
  defp store_raw!(user, raw) do
    sha = :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)
    key = "raw/#{user.id}/#{sha}.eml"
    :ok = storage().put(key, raw)
    {key, sha}
  end

  defp insert_message!(user, topic_id, parsed, {key, sha}) do
    Repo.insert!(%Message{
      user_id: user.id,
      topic_id: topic_id,
      message_id: parsed.message_id,
      in_reply_to: parsed.in_reply_to,
      refs: parsed.refs,
      from_address: parsed.from,
      to_addresses: parsed.to,
      subject: parsed.subject,
      date_header: parsed.date,
      raw_key: key,
      raw_sha256: sha,
      body_text: parsed.text,
      body_html: parsed.html
    })
  end

  ## PubSub (LiveViews call subscribe/1 in mount)

  def subscribe(user), do: Phoenix.PubSub.subscribe(__MOD__.PubSub, channel(user))

  defp broadcast(user, event), do: Phoenix.PubSub.broadcast(__MOD__.PubSub, channel(user), event)
  defp channel(user), do: "mail:#{user.id}"

  defp notify({:ok, message}, user, event) do
    broadcast(user, {:mail, event, message.id})
    {:ok, event, message}
  end

  defp notify(error, _user, _event), do: error

  defp parser, do: Application.get_env(:__APP__, :mail_parser, __MOD__.Mail.Parser.Basic)
  defp storage, do: Application.get_env(:__APP__, :storage, __MOD__.Storage.Local)
end
EOF

# ----------------------------------------------------------------- tests ---
write "test/$APP/mail_test.exs" <<'EOF'
defmodule __MOD__.MailTest do
  # async: false because the mailbox process is not a descendant of the test
  # process, so it needs the sandbox in shared mode.
  use __MOD__.DataCase, async: false

  import __MOD__.AccountsFixtures
  alias __MOD__.Mail

  setup do
    {:ok, user: user_fixture()}
  end

  test "unknown sender is held in the screener", %{user: user} do
    assert {:ok, :held, message} = Mail.ingest(user, eml("new@example.com", "Hi", "m1@x"))
    assert is_nil(message.topic_id)
    assert [%{sender: "new@example.com", count: 1}] = Mail.list_screener(user)
  end

  test "approving routes held mail into the chosen stream", %{user: user} do
    Mail.ingest(user, eml("news@example.com", "Weekly", "m1@x"))

    assert {:ok, 1} = Mail.approve_sender(user, "news@example.com", :feed)
    assert [%{subject: "Weekly"}] = Mail.list_topics(user, :feed)
    assert Mail.list_screener(user) == []
  end

  test "replies join the existing topic", %{user: user} do
    {:ok, 0} = Mail.approve_sender(user, "anna@example.com", :imbox)

    {:ok, :delivered, first} = Mail.ingest(user, eml("anna@example.com", "Plan", "m1@x"))

    {:ok, :delivered, second} =
      Mail.ingest(user, eml("anna@example.com", "Re: Plan", "m2@x", "In-Reply-To: <m1@x>\n"))

    assert first.topic_id == second.topic_id
  end

  test "blocked senders are dropped", %{user: user} do
    {:ok, _} = Mail.block_sender(user, "spam@example.com")
    assert {:ok, :dropped, nil} = Mail.ingest(user, eml("spam@example.com", "Buy", "m1@x"))
  end

  test "unauthenticated mail from an approved sender is held", %{user: user} do
    {:ok, 0} = Mail.approve_sender(user, "ceo@example.com", :imbox)

    assert {:ok, :held, _} =
             Mail.ingest(user, eml("ceo@example.com", "Wire", "m1@x"), authenticated: false)
  end

  test "concurrent ingests for the same user all succeed", %{user: user} do
    results =
      1..20
      |> Task.async_stream(
        fn i -> Mail.ingest(user, eml("s#{i}@example.com", "Hi #{i}", "m#{i}@x")) end,
        max_concurrency: 20
      )
      |> Enum.map(fn {:ok, result} -> result end)

    assert Enum.all?(results, &match?({:ok, :held, _}, &1))
    assert length(Mail.list_screener(user)) == 20
  end

  defp eml(from, subject, id, extra \\ "") do
    """
    From: #{from}
    To: me@example.com
    Subject: #{subject}
    Message-ID: <#{id}>
    #{extra}Date: Sat, 05 Dec 2026 10:00:00 +0000
    MIME-Version: 1.0
    Content-Type: text/plain; charset=utf-8

    Hello
    """
    |> String.replace("\n", "\r\n")
  end
end
EOF

# ---------------------------------------------------- config & dev extras ---
cat >> config/test.exs <<EOF

# Raw mail goes to a throwaway directory in tests
config :$APP, :storage_dir, "tmp/test_storage"
EOF

cat >> config/dev.exs <<EOF

# Raw mail goes to priv/storage by default. To use MinIO instead:
# config :$APP, :storage, ${MOD}.Storage.S3
# config :$APP, :s3_bucket, "mail"
# config :ex_aws, access_key_id: "minioadmin", secret_access_key: "minioadmin"
# config :ex_aws, :s3, scheme: "http://", host: "localhost", port: 9000, region: "us-east-1"
EOF

printf '\n/tmp/\n/priv/storage/\n' >> .gitignore

cat > docker-compose.yml <<'EOF'
services:
  db:
    image: postgres:17
    environment:
      POSTGRES_USER: postgres
      POSTGRES_PASSWORD: postgres
    ports: ["5432:5432"]
    volumes: [pgdata:/var/lib/postgresql/data]
  minio:
    image: minio/minio
    command: server /data --console-address ":9001"
    environment:
      MINIO_ROOT_USER: minioadmin
      MINIO_ROOT_PASSWORD: minioadmin
    ports: ["9000:9000", "9001:9001"]
    volumes: [miniodata:/data]
volumes:
  pgdata: {}
  miniodata: {}
EOF

mkdir -p priv/dev
printf 'From: Anna <anna@example.com>\r\nTo: me@example.com\r\nSubject: Hello\r\nMessage-ID: <hello-1@example.com>\r\nDate: Sat, 05 Dec 2026 10:00:00 +0000\r\nMIME-Version: 1.0\r\nContent-Type: text/plain; charset=utf-8\r\n\r\nHi there\r\n' > priv/dev/hello.eml

mix format

cat <<EOF

Done. Next:
  cd $APP
  docker compose up -d
  mix ecto.setup
  mix test
  mix phx.server        # register a user, then in iex -S mix:
                        #   user = ${MOD}.Repo.one(${MOD}.Accounts.User)
                        #   ${MOD}.Mail.ingest(user, File.read!("priv/dev/hello.eml"))
EOF
