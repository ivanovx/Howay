# Project Structure

## Scope and classification

This analysis covers the application under `src/postbox`; sibling repository folders, including `ui/`, are outside the requested `src` scope. The analyzed application is a server-rendered Phoenix backend with a small JavaScript/CSS asset bundle, rather than a standalone frontend or an API-only service.

## Top-level layout

| Path | Role |
|---|---|
| `src/postbox/lib/postbox/` | Domain contexts, Ecto schemas, storage adapters, and mail processing |
| `src/postbox/lib/postbox_web/` | Phoenix endpoint/router, controllers, LiveViews, components, and web authentication |
| `src/postbox/config/` | Common, development, production, runtime, and test configuration |
| `src/postbox/priv/repo/migrations/` | PostgreSQL schema migrations |
| `src/postbox/assets/` | Browser JavaScript/CSS, bundled by esbuild and Tailwind |
| `src/postbox/test/` | Context, controller, LiveView, and authentication tests |
| `src/postbox/priv/` | Static assets, translations, and repository seed/migration data |

Measured source inventory: `lib/` contains 36 `.ex` files and 2 `.heex` templates (38 files total): 18 under `postbox/`, 18 under `postbox_web/`, and 2 templates in the web tree. There are 11 `*_test.exs` test files and 2 database migration files. Dependency/build trees (`deps/`, `_build/`) are excluded.

## Layers and functional areas

- **Web transport and rendering:** `PostboxWeb.Endpoint`, `PostboxWeb.Router`, controllers, HEEx templates, and LiveViews.
- **Application/domain contexts:** `Postbox.Accounts` and `Postbox.Mail`.
- **Persistence:** `Postbox.Repo` and Ecto schemas for users, tokens, mail screening, topics, messages, and attachments.
- **Infrastructure adapters:** `Postbox.Storage.Local` and `Postbox.Storage.S3`; configurable mail parser behavior with a basic Elixir implementation.
- **Runtime supervision:** `Postbox.Application` starts the Repo, telemetry, PubSub, per-user mailbox Registry/Supervisor, and endpoint.
- **Browser assets:** Phoenix LiveView client, colocated hooks, and Tailwind styling.

The current implemented web workflows are the landing page and account registration, login/magic-link confirmation, settings, password update, and logout. The mail domain contains an ingest/screen/thread/store pipeline and sender moderation operations, but the source explicitly states that an SMTP edge and mail UI do not yet exist.

## Runtime entry points

- OTP application: `Postbox.Application.start/2`.
- HTTP/WebSocket server: `PostboxWeb.Endpoint`; default local port is 4000.
- Browser routes: `GET /`, `/users/register`, `/users/log-in`, `/users/log-in/:token`, `/users/settings`, and `/users/settings/confirm-email/:token`; form/session endpoints include `POST /users/log-in`, `POST /users/update-password`, and `DELETE /users/log-out`.
- Development-only route: `/dev/dashboard` when `:dev_routes` is enabled.
- Mail domain entry point: public `Postbox.Mail.ingest/3`, called by tests and described as the future SMTP edge; no SMTP listener is wired into the supervision tree.

## Configuration and build files

- `mix.exs`: Elixir requirement, dependencies, application startup metadata, test/build aliases, and asset build commands.
- `config/config.exs`: Ecto repo registration, endpoint defaults, asset compiler configuration, and application-wide values.
- `config/dev.exs`, `config/test.exs`, `config/prod.exs`: environment-specific database, web, static asset, and logging configuration.
- `config/runtime.exs`: runtime port and production configuration sourced from environment variables, including `DATABASE_URL`, `SECRET_KEY_BASE`, `PHX_HOST`, and `POOL_SIZE`.
- `priv/repo/migrations/*.exs`: data schema and indexes.
- `docker-compose.yml`: local PostgreSQL 17 and MinIO services.
- `assets/js/app.js`, `assets/css/app.css`: LiveView client bootstrapping and Tailwind/DaisyUI theme styling.

