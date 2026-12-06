defmodule Postbox.Mail.Parser do
  @moduledoc """
  Parsing boundary. The Elixir implementation below is a stand-in; the Rust
  NIF (or a separate parser process) becomes a second implementation of this
  behaviour, selected with `config :postbox, :mail_parser, Module`.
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
