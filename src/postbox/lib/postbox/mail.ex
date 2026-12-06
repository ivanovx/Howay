defmodule Postbox.Mail do
  @moduledoc """
  Mail pipeline: parse -> screen -> thread -> store -> broadcast.

  `ingest/3` is the single entry point. The SMTP edge and the tests both call
  it, so the web UI can be built on real data before SMTP exists.

  Writes (ingest, approve, block) are serialised per user through
  `Mail.Mailbox`; reads are plain queries.

  Returns `{:ok, :delivered | :held | :dropped, message | nil}`.
  """
  import Ecto.Query

  alias Postbox.Repo
  alias Postbox.Mail.{Clearance, Mailbox, Message, Topic}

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

  def subscribe(user), do: Phoenix.PubSub.subscribe(Postbox.PubSub, channel(user))

  defp broadcast(user, event), do: Phoenix.PubSub.broadcast(Postbox.PubSub, channel(user), event)
  defp channel(user), do: "mail:#{user.id}"

  defp notify({:ok, message}, user, event) do
    broadcast(user, {:mail, event, message.id})
    {:ok, event, message}
  end

  defp notify(error, _user, _event), do: error

  defp parser, do: Application.get_env(:postbox, :mail_parser, Postbox.Mail.Parser.Basic)
  defp storage, do: Application.get_env(:postbox, :storage, Postbox.Storage.Local)
end
