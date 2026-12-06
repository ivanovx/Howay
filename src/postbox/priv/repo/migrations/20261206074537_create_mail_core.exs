defmodule Postbox.Repo.Migrations.CreateMailCore do
  use Ecto.Migration

  def change do
    create table(:clearances, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :sender, :string, null: false
      add :status, :string, null: false, default: "pending"
      add :stream, :string
      timestamps(type: :utc_datetime)
    end

    create unique_index(:clearances, [:user_id, :sender])

    create table(:topics, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :subject, :text, null: false
      add :stream, :string, null: false, default: "imbox"
      add :state, :string, null: false, default: "active"
      add :last_activity_at, :utc_datetime_usec, null: false
      timestamps(type: :utc_datetime)
    end

    create index(:topics, [:user_id, :stream, :state, :last_activity_at])

    create table(:messages, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      # NULL topic_id = held in the Screener until the sender is approved
      add :topic_id, references(:topics, type: :binary_id, on_delete: :delete_all)
      add :message_id, :string
      add :in_reply_to, :string
      add :refs, {:array, :string}, null: false, default: []
      add :from_address, :string, null: false
      add :to_addresses, {:array, :string}, null: false, default: []
      add :subject, :text
      add :date_header, :string
      add :raw_key, :string, null: false
      add :raw_sha256, :string, null: false
      # TODO(encryption): plaintext until the key model is decided
      add :body_text, :text
      add :body_html, :text
      timestamps(type: :utc_datetime)
    end

    create index(:messages, [:topic_id])
    create index(:messages, [:user_id, :message_id])
    create index(:messages, [:user_id, :from_address])

    create table(:attachments, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :message_id, references(:messages, type: :binary_id, on_delete: :delete_all),
        null: false

      add :filename, :string
      add :content_type, :string
      add :size, :bigint
      add :s3_key, :string, null: false
      add :sha256, :string, null: false
      timestamps(type: :utc_datetime)
    end

    create index(:attachments, [:message_id])
    create index(:attachments, [:sha256])
  end
end
