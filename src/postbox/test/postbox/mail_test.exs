defmodule Postbox.MailTest do
  # async: false because the mailbox process is not a descendant of the test
  # process, so it needs the sandbox in shared mode.
  use Postbox.DataCase, async: false

  import Postbox.AccountsFixtures
  alias Postbox.Mail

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
