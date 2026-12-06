defmodule Postbox.Mail.Mailbox do
  @moduledoc """
  One process per user. Every write to a user's mail (ingest, approve, block)
  goes through it, so threading and screening decisions for that user are
  serialised, while different users run fully in parallel.

  Started on demand under `Postbox.Mail.MailboxSupervisor`, registered in
  `Postbox.Mail.Registry`, and stops itself after being idle.

  The Registry is node-local. Cluster-wide uniqueness (Horde, :global or :pg)
  is a later step; callers only use `call/2`, so nothing else changes then.
  """
  use GenServer, restart: :transient
  require Logger

  alias Postbox.Mail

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
    case Registry.lookup(Postbox.Mail.Registry, user_id) do
      [{_pid, _}] ->
        :ok

      [] ->
        case DynamicSupervisor.start_child(Postbox.Mail.MailboxSupervisor, {__MODULE__, user_id}) do
          {:ok, _pid} -> :ok
          {:error, {:already_started, _pid}} -> :ok
        end
    end
  end

  defp via(user_id), do: {:via, Registry, {Postbox.Mail.Registry, user_id}}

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

  defp dispatch({:approve_sender, user, sender, stream}),
    do: Mail.do_approve_sender(user, sender, stream)

  defp dispatch({:block_sender, user, sender}), do: Mail.do_block_sender(user, sender)
end
