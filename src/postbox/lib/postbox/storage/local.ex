defmodule Postbox.Storage.Local do
  @moduledoc "Disk-backed storage for dev and tests."
  @behaviour Postbox.Storage

  @impl true
  def put(key, data) do
    path = path(key)

    with :ok <- File.mkdir_p(Path.dirname(path)) do
      File.write(path, data)
    end
  end

  @impl true
  def get(key), do: File.read(path(key))

  defp path(key), do: Path.join(Application.get_env(:postbox, :storage_dir, "priv/storage"), key)
end
