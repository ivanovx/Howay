# Existing Data Model

The persistence layer uses Ecto with PostgreSQL and binary UUID primary/foreign keys. Schema and field details below are taken from the two application migrations and matching Ecto schemas.

## Entities

### User — `users`

- `id` (binary UUID primary key), `email` (case-insensitive `citext`, required and unique), `hashed_password` (nullable), `confirmed_at` (UTC datetime), timestamps.
- Schema-only fields: `password` (virtual, redacted), `authenticated_at` (virtual).
- User owns many `users_tokens`, `clearances`, `topics`, and `messages` through their foreign keys.

### UserToken — `users_tokens`

- `id` (binary UUID primary key), `user_id` (required FK to users; cascade delete), `token` (required binary), `context` (required string), `sent_to`, `authenticated_at`, insertion timestamp (no update timestamp).
- Unique index on `(context, token)`; secondary index on `user_id`.
- Used for login/session and email-change token contexts.

### Clearance — `clearances`

- `id`, `user_id` (required FK to users; cascade delete), `sender` (required string), `status` (required string, default `pending`), optional `stream`, timestamps.
- Unique index on `(user_id, sender)`.
- Ecto enum values: status `pending|approved|blocked`; stream `imbox|feed|paper_trail`.

### Topic — `topics`

- `id`, `user_id` (required FK to users; cascade delete), `subject` (required text), `stream` (required string, default `imbox`), `state` (required string, default `active`), `last_activity_at` (required microsecond UTC datetime), timestamps.
- Has many messages. Composite query index on `(user_id, stream, state, last_activity_at)`.
- Ecto enum values: stream `imbox|feed|paper_trail`; state `active|reply_later|set_aside`.

### Message — `messages`

- `id`, `user_id` (required FK to users; cascade delete), nullable `topic_id` (FK to topics; cascade delete), `message_id`, `in_reply_to`, `refs` (required string array, default empty), `from_address` (required string), `to_addresses` (required string array, default empty), `subject`, `date_header`, `raw_key` (required string), `raw_sha256` (required string), `body_text`, `body_html`, timestamps.
- Has many attachments. A null `topic_id` denotes held mail awaiting sender approval.
- Indexes on `topic_id`, `(user_id, message_id)`, and `(user_id, from_address)`.

### Attachment — `attachments`

- `id`, `message_id` (required FK to messages; cascade delete), `filename`, `content_type`, `size` (bigint), `s3_key` (required string), `sha256` (required string), timestamps.
- Indexes on `message_id` and `sha256`.
- The basic parser explicitly does not extract attachments yet; the model/table are present.

## Relationships and transaction boundaries

- User → tokens, clearances, topics, and messages: one-to-many.
- Topic → messages: one-to-many; a message may have no topic while held.
- Message → attachments: one-to-many.
- Account email update and password update/token invalidation use Repo transactions.
- Mail delivery/hold and sender approval/block wrap relational updates in Repo transactions. Raw message bytes are written to the configured storage adapter before the database transaction starts.

## Key entities

1. **User** — account identity and confirmation/password state.
2. **UserToken** — hashed email tokens and persisted revocable sessions.
3. **Clearance** — per-user sender allow/block/screening decision.
4. **Topic** — per-user mail thread and stream/state grouping.
5. **Message** — parsed headers/body plus pointer and checksum for raw EML.
6. **Attachment** — attachment metadata and storage key linked to a message.

