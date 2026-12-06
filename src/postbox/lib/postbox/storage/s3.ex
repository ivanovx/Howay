defmodule Postbox.Storage.S3 do
  @moduledoc "S3 / MinIO storage via ExAws. Enable with `config :postbox, :storage, #{inspect(__MODULE__)}`."
  @behaviour Postbox.Storage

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

  defp bucket, do: Application.fetch_env!(:postbox, :s3_bucket)
end
