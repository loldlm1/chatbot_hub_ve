# Architecture and current state

## Ownership

| Repository | Authority |
| --- | --- |
| `spree_store_ve` | Rails commerce/admin/API, native catalog and variant IDs, media, money, fiscal records |
| `spree-storefront-FE` | Next public storefront and PDF presentation; server-side commerce/search adapters |
| `agentic_assistant_platform_ve` | Phoenix assistant/chat/search/widget, scoped derived knowledge, workflows and diagnostics |

Resolve independent repositories from the umbrella or maintained worktrees;
relative sibling paths inside an isolated worktree may not contain all three.
`spree_store_ve/docs/agent-context.md` owns the wider commerce map. Each repository owns
its AGENTS, `.codex` configuration, skill selection and verification gates.

The platform is a private SaaS boundary. Keep retired Rails public storefront,
Python inference sidecar and AGPL builder retired. Generic third-party skill
examples do not authorize adding their frameworks, services or dependencies.

## Domain and trust model

- Core contexts: `Accounts`, `Tenants`, `ApiKeys`, `Chat`, `LLM`, `RAG`, `Usage`,
  `Audit`; commerce-specific contexts: `Ecommerce`, `Catalog`, `Integrations`.
- Organizations and tenants have explicit memberships; this is not a single
  tenant-owner foreign key. Assistants have a tenant or organization owner,
  never both. Organization assistants search only active authorized knowledge
  scopes/memberships; request parameters cannot widen them.
- Contexts and database queries enforce ownership. Jobs carry trusted owner
  identity and reestablish scope; controller/UI gating alone is insufficient.
- Organization provider credentials stay separate from tenant credentials.
  Live-fact requests are grouped by owning tenant and connection, with bounded
  fan-out. Cross-owner shared caches must include effective scope/configuration.
- Active internal owner operators administer the platform. Historical admin/
  viewer role tables are not the current access policy.

## Data and execution

PostgreSQL owns durable state: tenants/organizations/assistants, digest tokens,
encrypted outbound credentials, conversations and safe memory, derived catalog,
RAG chunks, workflow versions/assignments/evidence, usage and audit records.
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

`Req` implements outbound commerce/provider adapters behind behaviours. Mox and
Bypass provide isolated test boundaries. Internal LLM routing owns attempts,
provider admission, budgets and safe diagnostics; it is not a browser SDK.
Accepted memory is durable and scoped in PostgreSQL. See [workflows](workflows.md).

## HTTP and browser boundaries

The backend currently serves health/status, scoped storefront search and catalog
callbacks. Admin/v1 widget controllers, views, LiveView sockets and static asset
serving are retired. A replacement chat API is not exposed yet. The accepted
engine conversion and durable v2 transport will supply that boundary in later
sprints; no request falls back to a canned or legacy widget response.

Next still calls Phoenix search server-side. Custom `spree_product_<integer>`
citation IDs remain distinct from native Store API v3 product/variant IDs.
Search cards are navigation-only; Rails retains commerce authority.

The original workflow/Assistant/Widget/AgentMemory/LLM domains and historical
schema still compile for retained offline fixtures/evaluation. They have no old
HTTP entrypoints, and their queues are paused where they could initiate inference
or memory work. Sprint 4 owns their coherent consumer/schema removal. No old jobs
are imported into the fresh QA database. Account/token/audit, commerce/catalog,
RAG/local embedding and retention services remain.

Frozen browser inputs are disconnected, listed exactly in
[operations](operations.md#disconnected-frontend-inputs). They remain for the
future frontend owner; their preservation is not a claim that the removed
LiveView dependencies or old endpoints still support those bundles/tests.

## Implemented state and limits

- BeamWeaver 1.0.0 and ReqLLM 1.29.0 have a separate transport bridge under
  `Providers`. It resolves tenant connection references per call and does not
  replace the active inference path yet. BeamWeaver owns iteration/tool execution;
  ReqLLM supplies HTTP transport. See the [transport boundary](operations.md#provider-transport-boundary).
- Tenant provider connections use identity/generation-bound encrypted envelopes,
  one primary authentication mode and a disabled-by-default OpenRouter fallback.
  OAuth verification, short leases, fenced rotation, scheduled/demand refresh and
  generation checks are implemented separately from the old runtime.
  Pending verification and uncertain rotation cannot supply inference credentials.
  The selected transport has no supported quota/reset probe. Offline acceptance
  does not establish a real account connection or provider inference.
- Technical rename and chunk/keyword search are implemented. Nine pinned shared
  skills support four distinct native read-only roles: Phoenix researcher,
  platform reviewer, widget TypeScript and web UI/UX with visual art direction.
  Main owns all writes; at most two helpers run concurrently. Fresh native checks
  verified root/nested discovery, role settings and committed skill reads; UI/UX
  and reviewer independently inspected real desktop/phone login captures. See the
  [agent guide](../AGENTS.md) and
  [visual review workflow](operations.md#project-agent-and-visual-review-checks).
- Workflow source compilation, immutable persistence, scoped assignments,
  simulation/evaluation and guarded runtime selection are implemented. Live
  planned chat resolves supported assignments or returns bounded unavailable.
  Static `planned_tool_answer` fallback was retired; template assets remain inputs.
- Phase 69's original default-flip/live-observation/rollback gate was not accepted
  at its closeout. Later Phase 70 recorded static retirement and bounded historical
  staging evidence. Neither supplies current infrastructure or production proof.
- Production/organization workflow adoption, arbitrary live graph execution,
  persisted approval decisions and side-effecting tools remain deferred.
  Organization diagnostics/accounting and ambiguous-timeout cost attribution have
  limits; async memory work is not an unlimited or free resource.
- RAG/LLM/widget redesign and Flutter remain future plans. Spree 6 rc4 and native
  SDK 2 rc4 retain release-candidate limits. No defined staging/production VPS,
  deployment, external-provider activation or new semantic-search quality claim.

[Operations](operations.md) records the bounded local acceptance outcome and
recovery prerequisites. Historical prose is available through Git, not a second
maintained archive or context tree.
