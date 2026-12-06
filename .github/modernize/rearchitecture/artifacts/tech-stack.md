# Existing Technology Stack

## Language and runtime

- Elixir project; `mix.exs` requires `~> 1.17`.
- OTP application starts through `Postbox.Application`; no exact Erlang/OTP version is pinned in the analyzed source.
- PostgreSQL is the configured relational database; local Compose image is PostgreSQL 17.
- Browser code is plain JavaScript bundled with esbuild; no standalone frontend framework is used under `src/postbox/assets`.

## Frameworks and libraries

Direct dependencies and resolved versions from `mix.exs` + `mix.lock`:

| Dependency | Resolved version / source | Role visible in source/config |
|---|---|---|
| Phoenix | 1.8.17 | HTTP router, endpoint, controller and rendering framework |
| Phoenix LiveView | 1.2.15 | Interactive account pages and LiveView websocket |
| Phoenix HTML | 4.4.0 | HTML helpers and templates |
| Phoenix Ecto | 4.7.0 | Phoenix/Ecto integration |
| Ecto SQL | 3.15.0 | Database access and migrations |
| Postgrex | 0.23.0 | PostgreSQL adapter |
| Bandit | 1.15.0 | Phoenix HTTP server adapter |
| bcrypt_elixir | 3.3.2 | Password hashing |
| gen_smtp | 1.3.0 | `:mimemail` parser dependency used by the basic mail parser |
| ex_aws | 2.6.1 | AWS-compatible storage client |
| ex_aws_s3 | 2.6.1 | S3-compatible storage adapter |
| hackney | 1.25.0 | HTTP client dependency for AWS integration |
| sweet_xml | 0.7.5 | XML parsing dependency for AWS integration |
| Jason | 1.4.5 | JSON codec |
| Gettext | 1.1.0 | Translation backend |
| Telemetry Metrics | 1.2.0 | Application metric definitions |
| Telemetry Poller | 1.3.0 | Periodic VM/system metrics |
| DNS Cluster | 0.2.0 | Optional node discovery |
| Phoenix Live Dashboard | 0.8.7 | Development dashboard |
| Phoenix Live Reload | 1.7.0 | Development-only code reload |
| esbuild | 0.10.1 | JavaScript asset bundling |
| Tailwind | 0.5.2 | CSS build integration; Tailwind 4.3.3 binary configured |
| DaisyUI | 5.5.20 (Git tag) | Tailwind component/theme plugin |
| Heroicons | 2.2.0 (Git tag) | Icon assets |
| lazy_html | 0.1.16 | Test-only HTML parsing |

The lockfile contains the full resolved transitive dependency graph. Dev and test dependencies are marked in `mix.exs`; no target stack or migration recommendation is inferred here.

## Configuration facts

- Development and test Repo settings point to a local PostgreSQL server; production requires `DATABASE_URL` and `SECRET_KEY_BASE`.
- Production runtime config accepts `PORT` (default 4000), `PHX_HOST` (default `example.com`), `POOL_SIZE` (default 10), and optional `ECTO_IPV6`/`DNS_CLUSTER_QUERY`.
- Local raw-mail storage defaults to `priv/storage`; S3 storage is an adapter requiring application configuration such as `:s3_bucket`.
- `assets.build` and `assets.deploy` are Mix aliases; production assets are digested into `priv/static`.
- No API schema/OpenAPI, queue consumer, or SMTP listener configuration was found in the analyzed application source.

