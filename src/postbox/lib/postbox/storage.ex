defmodule Postbox.Storage do
  @moduledoc "Blob storage for raw .eml files and attachments."
  @callback put(key :: String.t(), data :: binary()) :: :ok | {:error, term()}
  @callback get(key :: String.t()) :: {:ok, binary()} | {:error, term()}
end
