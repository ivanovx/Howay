defmodule Postbox.Mail.Parser.Basic do
  @moduledoc """
  Stand-in parser on top of gen_smtp's `:mimemail`. Extracts headers and the
  first text/plain and text/html parts. No attachments, no encoded-word
  decoding, no sanitizing: that is the job of the Rust engine.
  """
  @behaviour Postbox.Mail.Parser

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

  defp bodies({_t, _s, _h, _p, parts}, acc) when is_list(parts),
    do: Enum.reduce(parts, acc, &bodies/2)

  defp bodies(_other, acc), do: acc

  defp address(nil), do: nil

  defp address(value) do
    case Regex.run(~r/<([^<>\s]+@[^<>\s]+)>/, value) ||
           Regex.run(~r/([^\s<>",;]+@[^\s<>",;]+)/, value) do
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
