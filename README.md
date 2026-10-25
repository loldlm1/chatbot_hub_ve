# Agentic Assistant Platform VE

Private multi-tenant assistant platform for Venezuela. E-commerce is the first
vertical; organizations can connect multiple storefront tenants through explicit
memberships and assistant knowledge scopes.

The application is Phoenix/LiveView with PostgreSQL and Oban. Its current OTP
application is `agentic_assistant_platform_ve`; modules use
`AgenticAssistantPlatformVe`. The technical rename is complete. Two built-in
BeamWeaver profiles serve shoppers and native Spree staff. The private admin frame
and scoped execution monitor retain filtered content for at most 30 days. The native
Rails dashboard mount and two-node 50-storefront/five-admin capacity are validated
locally with synthetic inference. Bounded real OAuth inference and tool reads are
validated locally; production eligibility and throughput gates remain open.

## Local setup

Use the versions pinned in `.tool-versions` and `mix.lock`: Elixir 1.19.6/OTP 28.5.0.8,
Node/npm for assets, and PostgreSQL with `vector`, `pg_trgm`, `citext`, `pgcrypto`.
Rails and the Next storefront are independent repositories/toolchains.

Before setup, select an owned development database. `mix setup` creates/migrates
that database, prints the native-profile setup guidance and installs/builds npm-managed assets.
It does not provision a tenant, operator, widget, origins or commerce credentials.
Never run reset/setup against preserved data as a debugging shortcut.

```sh
mix setup
mix phx.server
```

Development defaults to the local PostgreSQL Unix socket and
`agentic_assistant_platform_ve_dev`. Set `PGHOST`, `PGUSER`, `PGPASSWORD` and
`PGDATABASE` privately when needed. Test database selection uses
`MIX_TEST_PARTITION`, not `PGDATABASE`.

Keep `TOKEN_DIGEST_SECRET` stable for each persistent environment. Production
also requires its own encryption key and other runtime secrets; development/test
constants are local conveniences, never deployment keys. See
[recovery](docs/operations.md#recovery-and-infrastructure).

Create an active owner operator with `ADMIN_EMAIL`/`ADMIN_PASSWORD` supplied
privately, then visit `/admin`:

```sh
mix accounts.create_operator
```

The task requires both values, never prints the password, rotates an existing
operator's password and enforces owner role. Status is preserved unless explicitly
changed. Do not put actual passwords into shell history or shared instructions.

Health endpoints are `GET /up` and `GET /api/v1/status`. Legacy local setup uses
port 4000. New provider controls require native HTTPS: supply owned certificate,
key, `ASSISTANT_PUBLIC_ORIGIN`, `ASSISTANT_TLS_CERT`, `ASSISTANT_TLS_KEY` and `PORT`
as described in [operations](docs/operations.md#local-resources-and-checks).

## Connect a storefront

1. Provision an active tenant through owner administration.
2. Configure its active Rails connection, exact `source_store_id`, encrypted
   outbound credential and `metadata.public_storefront_base_url` pointing to Next.
3. Enqueue catalog sync and inspect scoped sync/chunk status.
4. Give the Next server a separate Phoenix `integration:catalog:read` key.
   Give Rails callbacks a separate `integration:catalog:events` key if enabled.
5. For chat, separately enable the widget, allow its parent origin and create
   its low-privilege widget key. Search configuration does not enable live chat.

The custom Rails contract stays `/agentic-assistant-platform/v1`, version
`2026-05-07`, alongside Spree 6's native Store API v3. Phoenix search cards link
to native product detail; their citation IDs are never cart variants.

Storefront execution uses the built-in BeamWeaver/ReqLLM profile and defaults to
disabled. Local tests use explicit synthetic provider boundaries; document
embeddings remain deterministic unless deliberately configured. Bumblebee/model
downloads and real inference require intentional configuration. Public widget
and lexical retrieval contracts remain compatible. The owner provider panel has
separate tenant/organization registrations, encrypted API keys, official local
OAuth and exact model/reasoning proof. The owner panel lists supported account
models and updates discovery/verification progress automatically. Unverified
connections cannot serve inference. The admin profile also requires
current native Spree staff consent, authorization and exact write approvals.

## Verification

```sh
mix test path/to/relevant_test.exs
mix precommit
mix quality.agent
```

`mix precommit` is the normal code gate; `mix quality.agent` is the substantial
quality/audit gate. Both can touch selected local runtime artifacts; test aliases
create/migrate their database. See [operations](docs/operations.md) before running
checks against unfamiliar resources.

## Documentation

- [Agent guide](AGENTS.md): invariants, a scoped frontend and three read-only roles, seven pinned upstream skills and project-owned runtime guidance.
- [Architecture](docs/architecture.md): repository boundaries and current model.
- [Commerce and security contract](docs/ecommerce-integration-contract.md).
- [Agent execution and lifecycle](docs/workflows.md).
- [Operations, local acceptance and recovery](docs/operations.md).

These six narratives replace the historical phase tree. Git retains prior prose;
tracked schemas, examples, fixtures, diagrams and skill notices stay in place.
There is no defined staging/production VPS. Local validation does not authorize
remote activation, deployment or external-provider readiness.
