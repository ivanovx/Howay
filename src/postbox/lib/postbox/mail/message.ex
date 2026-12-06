defmodule Postbox.Mail.Message do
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
    belongs_to :user, Postbox.Accounts.User
    belongs_to :topic, Postbox.Mail.Topic
    has_many :attachments, Postbox.Mail.Attachment
    timestamps(type: :utc_datetime)
  end
end
