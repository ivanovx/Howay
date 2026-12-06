defmodule Postbox.Mail.Attachment do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "attachments" do
    field :filename, :string
    field :content_type, :string
    field :size, :integer
    field :s3_key, :string
    field :sha256, :string
    belongs_to :message, Postbox.Mail.Message
    timestamps(type: :utc_datetime)
  end
end
