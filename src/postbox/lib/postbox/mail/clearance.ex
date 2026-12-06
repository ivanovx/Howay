defmodule Postbox.Mail.Clearance do
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "clearances" do
    field :sender, :string
    field :status, Ecto.Enum, values: [:pending, :approved, :blocked], default: :pending
    field :stream, Ecto.Enum, values: [:imbox, :feed, :paper_trail]
    belongs_to :user, Postbox.Accounts.User
    timestamps(type: :utc_datetime)
  end
end
