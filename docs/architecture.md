# Architecture and current state

## Ownership

| Repository | Authority |
| --- | --- |
| `spree_store_ve` | Rails commerce/admin/API, native catalog and variant IDs, media, money, fiscal records |
| `spree-storefront-FE` | Next public storefront and PDF presentation; server-side commerce/search adapters |
| `agentic_assistant_platform_ve` | Phoenix assistant/chat/search, scoped derived knowledge and safe accounting |

Resolve independent repositories from the umbrella or maintained worktrees;
relative sibling paths inside an isolated worktree may not contain all three.
`spree_store_ve/docs/agent-context.md` owns the wider commerce map. Each repository owns
its AGENTS, `.codex` configuration, skill selection and verification gates.

The platform is a private SaaS boundary. Keep retired Rails public storefront,
Python inference sidecar and AGPL builder retired. Generic third-party skill
examples do not authorize adding their frameworks, services or dependencies.

## Domain and trust model

- Core contexts: `Accounts`, `Tenants`, `Organizations`, `ApiKeys`, `Providers`,
  singular `Assistant`, `Chat`, `RAG`, `Usage` and `Audit`. `Ecommerce`, `Catalog`
  and `Integrations` own derived commerce knowledge and synchronization.
- A tenant has zero or one organization through `tenants.organization_id`.
  Organization grouping grants no inference, retrieval or credential inheritance.
- Contexts and queries enforce fresh tenant ownership. Digest credentials select
  server scope; request parameters and model arguments cannot widen it.
- One tenant connection selects OpenAI OAuth or API-key mode. An explicitly enabled
  OpenRouter connection can provide one eligible fallback before visible text.
  Auth/scope/tool denials never trigger fallback; partial answers never splice providers.
- Active owner operators use the same scoped durable Chat service after fresh
  owner authorization and explicit tenant selection. A scoped native owner dashboard uses protected presentation adapters; broad management APIs and browser credential onboarding remain deferred.

## Data and execution

PostgreSQL owns tenants and organization groups, digest tokens, encrypted provider
and commerce credentials, redacted conversations and same-session summaries,
derived catalog/RAG chunks and traces, domain usage and safe run/request audit.
Extensions are `vector`, `pg_trgm`, `citext`, `pgcrypto`; Ecto constraints enforce
ownership and uniqueness. Oban handles durable external work and pruning.

Rails remains commerce truth. Phoenix catalog documents and identity/description/
commerce chunks are derived and rebuildable. Preserve source IDs/checksums,
exact decimal/null money and provenance; never infer inventory or exchange rates.
Full successful feed completion controls missing-product deletion. Failed or
partial pagination cannot authorize deletion.

Storefront search uses product chunks and lexical ranking, falling back to
product searchable text before indexing. Its endpoint disables query embeddings,
returns at most five public citations and performs no LLM/live-facts/sync call.
Local deterministic document embeddings are distinct from query embeddings.
Cache identity includes effective owner and embedding mode. Other chat retrieval
paths may use their configured embeddings/live-fact enrichment.

`Req` implements outbound adapters behind behaviours; Mox/Bypass isolate tests.
BeamWeaver owns the model/tool loop and summarization. ReqLLM owns transport only.
The shared application guard bounds all answer/summary/fallback dispatches,
per-node admission, deadlines, cancellation and safe accounting. PostgreSQL owns
accepted conversation state; BeamWeaver has no durable checkpoint/memory store.
See [execution and context](workflows.md).

## HTTP and browser boundaries

The backend currently serves health/status, scoped storefront search and catalog
callbacks. Legacy admin/v1 widget controllers, views, LiveView sockets and browser
bundles remain retired. `/owner/login` → `/owner/stores` →
`/owner/stores/:tenant_public_id/{setup,assistant,activity}` uses isolated encrypted owner
sessions and an explicit static asset allowlist. `Operations.OwnerConsole`
reauthorizes global owners and selected stores, serializes active-store mutations
with safe audit writes, and projects closed presentation data. Activity scopes both
sides of request/run joins and preserves exact nullable financial facts; no
customer-history view or operational credential/dispatch UI is introduced.
The v2 chat API exposes the durable assistant service with
widget-key scope, exact origins and a per-conversation capability. Redacted events
commit before content-free notification; subscribers catch up from owned durable
rows. Reconnect never regenerates an answer. No request falls back to a canned or
legacy widget response.

The native v2 widget mounts a shared Shadow DOM presentation in the actual host
document. Public and protected owner transports have separate credential paths;
the owner capability stays inside one encrypted HttpOnly cookie slot. Shared
`ChatStream` mechanics preserve admission, replay and lease limits with fresh
adapter-specific authorization on each page. Host adapters own explicit placement
and teardown. Production merchant authority remains a later backend contract.

Next's persistent root adapter uses the shared Spanish shopper presentation,
server-derived runtime configuration and explicit cart/zoom/purchase-rail hooks.
Its public key enters browser memory through a closed runtime action, outside
serialized page props and static output. Reload creates fresh client state.
Spree's native plugin route supplies an opt-in loopback DEV simulation under its
existing integration-manager permission intersection. It has no live transport
or production registration. See the [merchant backend handoff](ecommerce-integration-contract.md#future-merchant-companion-plan-2-discussion).

Next still calls Phoenix search server-side. Custom `spree_product_<integer>`
citation IDs remain distinct from native Store API v3 product/variant IDs.
Search cards are navigation-only; Rails retains commerce authority.

The old Workflow/Assistants/AgentMemory/organization-widget/custom-LLM domains,
exclusive workers, catalogs, analytics and seed imports are retired together.
Historical migrations are preserved; the terminal migration drops their 37 tables
in explicit FK order without CASCADE and restores mandatory tenant ownership on
Chat and retrieval traces. It refuses organization-owned retained rows. Bootstrap
uses a fresh owned target, preserving the matched pre-conversion DB for rollback.

The obsolete first-party admin/widget bundles, QA suites and launchers are retired.
Protected vendor browser bytes remain disconnected, listed in
[operations](operations.md#disconnected-frontend-inputs). Their preservation does
not imply support for removed LiveView dependencies or endpoints.

## Implemented state and limits

- BeamWeaver 1.0.0 runs the singular assistant through ReqLLM 1.29.0. Exactly two
  bounded read-only tools expose scoped search and fresh product facts. Every native
  search retains tenant/session/input provenance and one domain usage event.
- Chat persists accepted input plus its Oban job atomically, reserves reply sequence
  slots, serializes conversation execution and fences retries/cancellation by
  immutable generation. Accepted reply/summary/version updates commit together.
  The chat queue is enabled after durable transport verification. Lost workers
  settle bounded accounting and terminal state without automatically replaying a
  potentially billed request. Earlier orphan attempts cannot overwrite a live retry.
- Native same-conversation summarization keeps a recent window under conservative
  input estimates. Summaries cannot override current facts or grant authority.
  Safe runs/request accounting separates selected and provider-reported models, unknown usage/cost and explicit zero,
  independently of seven-day conversation detail; no raw prompt/provider body capture.
  Capability digests, durable attempt events, read-time expiry and scoped pruning
  protect anonymous history. A lean session identity can outlive expired detail.
- Encrypted tenant provider connections have one primary mode and a fallback that
  starts disabled. OAuth refresh uses short committed leases and generation fencing;
  uncertain rotation cannot supply credentials. Dedicated local OAuth import/refresh
  was verified. Genuine OAuth streaming/tools, native summary, enabled/disabled
  OpenRouter fallback, real cancellation and local semantic retrieval passed the
  bounded synthetic acceptance matrix on 2026-10-26.
  Quota/reset capability is unavailable on the selected transport. An opt-in acceptance
  tenant has a permanent scoped spending ledger and requires trusted execution authority
  before claim and every wire, including native summaries and fallback.
- Technical rename and chunk/keyword search are implemented. Seven pinned upstream
  skills plus project-owned runtime guidance support four distinct project roles:
  Phoenix researcher, platform reviewer, widget TypeScript and web frontend.
  Planning and three advisors stay read-only; frontend may edit only explicitly
  assigned authorized UI. Main owns backend/configuration/engine/browser/state,
  integration and final acceptance; at most two helpers run concurrently. Previous
  role/login evidence predates headless retirement; changed profiles require fresh
  native discovery before activation claims. Frontend changes require the explicitly accepted owner/widget scope; profile availability alone grants no authority. See the
  [agent guide](../AGENTS.md) and
  [visual review workflow](operations.md#project-agent-and-visual-review-checks).
- Protected historical workflow schemas/examples/diagrams remain byte-for-byte
  as retired, non-executable reference inputs. They cannot authorize runtime adoption.
- The accepted owner/widget frontend work is bounded to its native presentation and security adapters. Broad management APIs, retrieval redesign, hosted trace export,
  commerce mutations and deployment remain deferred. No defined staging/production
  VPS or remote publication is established by local backend acceptance.

[Operations](operations.md) records the bounded local acceptance outcome and
recovery prerequisites. Historical prose is available through Git, not a second
maintained archive or context tree.
