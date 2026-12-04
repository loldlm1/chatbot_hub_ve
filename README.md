# Agentic Assistant Platform — Phoenix & RAG

An Elixir/Phoenix backend for a multi-tenant, retrieval-grounded ecommerce assistant. The architecture separates transactional commerce (Rails), storefront presentation (Next.js), and assistant orchestration (Phoenix), so retrieved context never becomes the authority for stock, prices, or orders.

## Engineering overview

- **API design:** Versioned JSON APIs, scoped integration callbacks, idempotent chat turns, explicit cancellation/retry, and replayable server-sent events.
- **Retrieval:** PostgreSQL full-text search and pgvector, sparse/dense retrieval, scoring, citations, and traceable context. Oban runs catalog synchronization, chunk indexing, and embedding work.
- **Embeddings:** Provider boundary with a deterministic local-hash option for offline development and a Bumblebee/Nx/EXLA semantic option. The hash provider is a fixture-friendly fallback, not a semantic model.
- **Security:** Tenant-derived authorization, scoped credentials, encrypted provider connections, and separated public and owner-facing transports.
- **Verification:** ExUnit tests for retrieval, citations, grounding, embedding providers, and tenant boundaries; embedding benchmarks and semantic-readiness tooling.

```mermaid
flowchart LR
    Store[Next.js storefront] --> API[Phoenix JSON / SSE]
    Commerce[Rails commerce] --> Jobs[Oban indexing]
    API --> Retrieval[Scoped hybrid retrieval]
    Jobs --> DB[(PostgreSQL / pgvector)]
    Retrieval --> DB
    API --> Engine[Assistant orchestration]
    Retrieval --> Engine
    Engine --> Models[Model provider boundary]
```

**Evidence boundary:** This is a proprietary product implementation presented for engineering portfolio review. The repository documents local verification and bounded provider/model acceptance separately; it does not establish a deployed production service, SLA, or general retrieval-quality benchmark. Live provider credentials and private commerce integrations are not needed for the documented synthetic lexical setup.

Start with [architecture](docs/architecture.md), the [RAG implementation](lib/agentic_assistant_platform_ve/rag/), its [tests](test/agentic_assistant_platform_ve/rag/), and the [operational guide](docs/operations.md). The detailed development and integration instructions follow.

## Source availability and rights

First-party source code, documentation and assets are proprietary. All rights reserved by their respective copyright holders. Public source availability is for inspection and portfolio review; it is not a general license to use, modify or redistribute first-party materials. Applicable law and GitHub's terms still apply.

Third-party components remain governed by their own licenses. See the notices in [vendor/](vendor/) and the [pinned guidance attribution and licenses](.agents/skills/THIRD_PARTY_NOTICES.txt). This notice does not supersede any third-party license or grant rights to separately maintained integrations.

---

## Detailed project documentation

Private multi-tenant Phoenix platform for a tenant's store assistant. Rails owns
commerce; Next owns the public storefront. PostgreSQL/Ecto, Oban and local RAG
remain in this repository.

## Local setup

Use the versions pinned in `.tool-versions` and `mix.lock`: Elixir 1.19.6/OTP
28.5.0.8 and PostgreSQL with `vector`, `pg_trgm`, `citext`, `pgcrypto`. Node 24.16 builds the native owner and shared widget assets; the public assistant API remains JSON/SSE.

Select an absent owned development database through private `PGDATABASE` (plus
`PGHOST`/`PGUSER`/`PGPASSWORD` when needed), then run:

```sh
mix setup
```

Setup fetches dependencies and creates/migrates that database. It does not seed
workflow/model catalogs, provision credentials or reset data. Never use reset as
a debugging shortcut. Test selection uses `MIX_TEST_PARTITION`, not `PGDATABASE`.
Keep `TOKEN_DIGEST_SECRET` and `AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY` stable
and private for each persistent environment; preserve recovery material outside
Git and disposable task storage. Default local keys are not deployment keys.

Create a synthetic tenant directly through retained domain operations:

```sh
mix assistant.bootstrap --qa-id local-qa --name "Synthetic QA" --origin http://127.0.0.1:4173 --handoff /private/owned-directory/qa-handoff.json --sample-product
mix phx.server
```

The handoff must be absent, outside this checkout, with an owned parent directory
restricted to its owner (`0700`). The task writes a `0600` file containing the
one-time widget and catalog-read keys; it prints only a public tenant ID. Existing
files and repeated QA identities are refused without rotating keys. The optional
product is synthetic, local and lexical; its disabled commerce connection has no
credential and performs no sync, embedding or provider request.

## Product-owner dashboard

Build the native browser assets with `npm --prefix assets ci --ignore-scripts`
and `npm --prefix assets run build`, then start `mix phx.server` and open
`/owner/login`. Existing active platform owners can sign in, create/search stores
and open each store’s Setup, Assistant and Activity workspace. Setup covers display metadata,
bounded store expertise, optional organization grouping, exact origins and
purpose-specific keys. Activity shows safe audit/count summaries and nullable
request receipts; it never exposes customer conversations. Owners are provisioned privately through `Accounts`; there is no
public registration or merchant account access here.

The dashboard uses encrypted HttpOnly owner sessions, CSRF-protected native
forms, escaped templates and external CSS/TypeScript. Production cookies require
HTTPS and the stable endpoint secret. Provider/commerce credentials and owner
provisioning remain private local operations. Opening a dashboard never starts
inference, sync or provider refresh. See the [browser QA runbook](docs/operations.md#owner-dashboard-browser-qa).

Generated widget/catalog keys appear once after an explicit action. Copy the
handoff before leaving; it cannot be recovered. Rotation keeps the previous key
valid until you explicitly revoke it. If the response is lost, refresh the key
list, revoke any uncertain key and issue a new one; never retry automatically.

Assistant uses the shared v2 chat presentation through protected owner routes.
Register the dashboard’s configured exact origin in Setup, then explicitly start
a preview and send a message. The conversation capability stays inside the
encrypted HttpOnly session, never in JavaScript. Testing uses the normal configured
provider and can incur cost; page navigation performs no inference.

The secret-free native module is `/assets/widget/v2/index.js`; its exported mount
API uses Shadow DOM in the actual storefront document. Public transports keep
only a low-privilege widget key and conversation capability in memory. Close
detaches; Stop explicitly cancels. Reload starts fresh and replay never sends a
second inference request. See the [widget contract](docs/ecommerce-integration-contract.md#shared-v2-widget-and-private-owner-preview).

The Next storefront mounts this same Spanish shopping companion from its persistent
root adapter. Configure its server runtime with `PHOENIX_WIDGET_ORIGIN`,
`PHOENIX_WIDGET_TENANT_PUBLIC_ID` and a low-privilege `PHOENIX_WIDGET_TOKEN`;
missing or invalid configuration disables mounting. Storefront navigation retains
the conversation; cart, image zoom and purchase controls provide explicit placement
hooks. See the sibling storefront's maintained setup instructions.

Spree has a separate, explicitly enabled loopback DEV fixture preview at
`/dashboard/:storeId/ve/assistant-preview`. Its responses are simulated; production
excludes the preview. Live merchant activation and MCP authority remain the
[Plan 2 backend discussion](docs/ecommerce-integration-contract.md#future-merchant-companion-plan-2-discussion).

## Available backend surfaces

- `GET /up` and `GET /api/v1/status` are health endpoints.
- `POST /api/v1/storefront/search` retains its server integration token contract.
- The three `/api/v1/integrations/catalog/*` callbacks retain their catalog-event
  token and timestamp/idempotency requirements.
- `/api/v2/chat/conversations` provides capability-protected conversations,
  idempotent turns, explicit cancel/retry and replayable SSE. See the
  [chat contract](docs/ecommerce-integration-contract.md#v2-chat-http-contract).

The old `/admin`, `/widget/v1`, v1 widget/organization-widget endpoints, LiveView
sockets and legacy browser bundles are retired. Only allowlisted owner and v2 widget assets are served. Chat uses one BeamWeaver engine, encrypted
scoped provider connections and native same-conversation summarization. Old
workflow, organization chat, AgentMemory and custom LLM routing are retired;
historical migrations converge to the lean schema through terminal cleanup.

## Connect a storefront

Commerce configuration remains a scoped server/domain operation, with an active
Rails connection, exact `source_store_id`, encrypted outbound credential and
`metadata.public_storefront_base_url` pointing to Next. Catalog sync runs through
Oban. Next receives a separate `integration:catalog:read` key; Rails callbacks use
`integration:catalog:events`. The QA bootstrap grants read access only.

The Rails custom contract stays `/agentic-assistant-platform/v1`, version
`2026-05-07`, alongside Spree 6 Store API v3. Search citations do not grant cart or
variant authority. See the [contract](docs/ecommerce-integration-contract.md).
Local hash document embeddings remain an offline default; there is no default fake
inference provider. Real model/provider and semantic embedding acceptance is separate.

## Provider connections

With a persistent private Vault key loaded, connect from an owner-private file
outside Git; never put tokens in command arguments:

```sh
mix providers.connect --tenant-public-id <public-id> --role primary --auth-mode oauth --model <model-id> --credential-file /private/dedicated-login/auth.json --format codex --dedicated-source
mix assistant.status --tenant-public-id <public-id>
```

Use a dedicated one-off official login, preserving personal CLI auth. OAuth import
must pass refresh before credentials become usable. The encrypted database then
owns rotation; preserve the latest ciphertext and Vault key, and retire only the
verified import's owned plaintext source. Failed or uncertain refresh requires
recovery through the same connection, using `--reconnect <connection-id>`.

API-key support accepts `--credential-env OPENAI_API_KEY` or
`--credential-env OPENROUTER_API_KEY` with the matching primary/fallback role;
fallback starts disabled. OpenAI API-key live verification is deferred. Quota/reset
capability is unavailable on the selected transport. See
[onboarding and recovery](docs/operations.md#provider-connection-onboarding).
The assistant uses only ready enabled tenant connections. OpenAI API-key wire
support is tested with isolated fixtures; live API-key proof remains deferred.
The explicit `mix assistant.verify_live` task checks genuine OAuth, native summary,
OpenRouter fallback and local semantic retrieval with one persistent US$1 ledger.
See [live acceptance](docs/operations.md#live-provider-and-local-model-acceptance) for
private setup, the pinned model and current evidence. Fallback activation is explicit.

## Verification

```sh
mix test path/to/relevant_test.exs
mix precommit
mix quality.agent
```

Run heavy gates serially. Precommit runs the full retained offline suite;
quality runs size, dependency, security, Credo, Dialyzer and documentation gates.
Tests create/migrate the selected test database. See [operations](docs/operations.md)
for safe resource selection, private onboarding and disconnected frontend inputs.

## Documentation

- [Agent guide](AGENTS.md): branch synchronization, scoped frontend and three read-only roles, seven pinned upstream skills and project-owned runtime guidance.
- [Architecture](docs/architecture.md).
- [Commerce and security](docs/ecommerce-integration-contract.md).
- [Assistant execution/context](docs/workflows.md).
- [Operations and recovery](docs/operations.md).

These six narratives retain the current project context. Historical schemas,
examples, fixtures, diagrams and pinned skills stay byte-for-byte in place.
No staging/production VPS or deployment is authorized. Git publication requires
explicit task authorization and the verified branch synchronization gate.
