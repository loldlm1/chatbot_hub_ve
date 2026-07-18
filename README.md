# Agentic Assistant Platform VE

Private multi-tenant agentic assistant platform for Venezuela. E-commerce is
the first vertical, but the product boundary is broader: organizations can group
many tenant storefronts, and role-specific agentic assistants can search only
the tenant catalogs allowed by explicit knowledge scopes.

## Project Identity

- Product name: **Agentic Assistant Platform VE**
- OTP app: `agentic_assistant_platform_ve`
- Elixir namespace: `AgenticAssistantPlatformVe`
- Technical rebrand: deferred to the Phase 55 rename gate
- First vertical: e-commerce
- API style: REST JSON v1 plus Phoenix LiveView admin
- Database: PostgreSQL with `pgvector`, `pg_trgm`, `citext`, and `pgcrypto`
- Background jobs: Oban
- LLM integration: internal provider/router modules with fake and OpenRouter adapters

## Setup

```bash
mix setup
mix phx.server
```

Development and test database config defaults to the local PostgreSQL Unix socket on Ubuntu. Override it with env vars when needed:

```bash
PGUSER=postgres PGHOST=localhost PGPASSWORD=your-password mix setup
```

Token digests use a local HMAC pepper. This is not an API token; it is the secret the app uses to digest raw widget, integration, and admin tokens before storage. Generate one for local development with:

```bash
printf 'export TOKEN_DIGEST_SECRET="%s"\n' "$(mix phx.gen.secret)" >> .envrc
direnv allow
```

Create an internal owner operator before opening `/admin`. Admin access is
owner-only, and the password is never printed.

```bash
mix accounts.create_operator \
  --email owner@example.com \
  --password "$(openssl rand -base64 24)"
```

You can also use direnv-backed variables:

```bash
ADMIN_EMAIL=owner@example.com ADMIN_PASSWORD="change-this-long-password" mix accounts.create_operator
```

For an existing operator, the same task rotates the password, enforces the
`owner` role, and preserves the current status unless `--status` or
`ADMIN_STATUS` is explicitly provided. `--role` and `ADMIN_ROLE` are rejected.

Assets are built with the npm-managed Tailwind CLI configured in `assets/package.json`. This avoids relying on the Phoenix standalone Tailwind binary on Ubuntu machines where that binary may fail with CPU instruction incompatibilities. `mix setup` runs `npm install` through `mix assets.setup`; production builds should run the same Mix asset aliases in an environment with Node/npm available, or build assets in CI before release packaging.

Health/API checks:

```bash
curl http://localhost:4000/up
curl http://localhost:4000/api/v1/status
```

Widget setup is managed from `/admin` per tenant. Configure at least one widget origin, create a widget token, copy the one-time install snippet, and place it on the storefront. The widget is iframe-based, uses `/widget/v1/embed.js`, and talks to the existing `/api/v1/widget` endpoints with a browser-safe widget token.

For the full storefront onboarding flow, including tenant creation, origin allowlisting, connection settings, runtime env vars, catalog sync, RAG indexing, and common failure modes, see `docs/ecommerce-integration-contract.md`.

```html
<script
  async
  src="http://localhost:4000/widget/v1/embed.js"
  data-tenant-public-id="ten_abc123"
  data-widget-token="aapv_wgt_one_time_revealed_token"
></script>
```

OpenRouter is optional and server-only. The fake LLM provider remains the default for local development and tests unless config explicitly selects OpenRouter. To run the manual dry-run benchmark without spending credits:

```bash
mix openrouter.benchmark --dry-run --limit 1
```

When budget is available, configure the key only in `.envrc` or your secret manager:

```bash
export OPENROUTER_API_KEY=sk-or-v1-your-key
```

AgentMemory is durable and tenant-scoped. The app stores accepted memory only in
Postgres, derives summaries/commitments/conclusions/negative findings from
redacted safe context, and uses ContextAssembler to keep long sessions under the
attempt token budget. Local checks use fake providers by default:

```bash
mix test test/agentic_assistant_platform_ve/agent_memory/eval_fixture_test.exs
mix test test/agentic_assistant_platform_ve/agent_memory/baseline_eval_test.exs
mix test test/agentic_assistant_platform_ve/agent_memory/eval_suite_test.exs
mix test test/agentic_assistant_platform_ve/chat/prompt_builder_test.exs
```

RAG retrieval uses product chunks in PostgreSQL first, with product-level retrieval as a fallback before a tenant is indexed. The default local/test embedding provider is deterministic and zero-network:

```bash
mix rag.embedding_benchmark --provider local --limit 5
mix rag.reindex_chunks --tenant-public-id ten_abc123 --dry-run
mix rag.reindex_chunks --tenant-public-id ten_abc123
```

To try local semantic embeddings with Nx/Bumblebee/EXLA, enable Bumblebee explicitly. First run may download model artifacts and compile EXLA:

```bash
export RAG_EMBEDDING_PROVIDER=bumblebee
export RAG_BUMBLEBEE_ENABLED=true
export RAG_BUMBLEBEE_MODEL_ID=sentence-transformers/all-MiniLM-L6-v2
mix rag.embedding_benchmark --provider bumblebee --limit 5
```

Admin catalog sync jobs do not persist raw e-commerce provider tokens. Configure an e-commerce connection with a safe `runtime_env_var` value, then keep the actual provider token only in `.envrc` or a secret manager:

```bash
export SPREE_STORE_TOKEN=store-runtime-token
```

## Verification

```bash
mix format --check-formatted
mix compile --warnings-as-errors
mix test
```

The `mix precommit` alias is the normal local gate. It checks formatting,
compiles with warnings as errors, removes unused dependency locks, reports
compile-connected xref statistics, enforces module-size limits, and runs tests.

For non-trivial audits, hardening passes, or explicitly requested full-quality
work, additionally run `mix quality.agent`. It executes the full quality
baseline in fail mode and is not the default gate for every small change.

## Architecture Notes

- Tenant isolation is mandatory for all private data.
- Organization access is explicit: organizations group tenants through
  memberships, and organization assistants search only active knowledge-scope
  tenants.
- Browser chat requests use `tenant_public_id`, widget token, request `Origin`, and anonymous `session_id`.
- The embeddable storefront widget is loaded through a small script and
  platform-hosted iframe so storefront CSS cannot break widget UI.
- Integration/admin tokens are server-to-server only and must never be sent to the browser.
- The internal admin UI is available at `/admin` for active owner operators.
- API/widget/integration/admin tokens are stored only as HMAC-SHA256 digests. Raw generated tokens are shown only once.
- Sensitive operator actions write audit events with sanitized metadata.
- The first e-commerce contract is read-only: catalog, policies, and live facts.
- Do not store permanent full transcripts by default. Keep recent redacted messages for 7 days, then retain summaries, ratings, metrics, and retrieval traces.
- Product/catalog documents in this platform are derived data and can be rebuilt from e-commerce source APIs.

See:

- `docs/architecture.md`
- `docs/platform-rebrand.md`
- `docs/organization-tenant-model.md`
- `docs/ecommerce-integration-contract.md`
- `docs/llm-provider-evaluation.md`
- `docs/security.md`
