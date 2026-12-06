defmodule Postbox.Mail.Topic do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "topics" do
    field :subject, :string
    field :stream, Ecto.Enum, values: [:imbox, :feed, :paper_trail], default: :imbox
    field :state, Ecto.Enum, values: [:active, :reply_later, :set_aside], default: :active
    field :last_activity_at, :utc_datetime_usec
    belongs_to :user, Postbox.Accounts.User
    has_many :messages, Postbox.Mail.Message
    timestamps(type: :utc_datetime)
  end
end
