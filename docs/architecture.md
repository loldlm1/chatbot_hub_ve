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

## Browser boundaries

Phoenix LiveView owns the internal admin UI. The storefront widget is a small
loader plus platform-hosted iframe: parent CSS/context cannot grant private
access. Widget token/origin checks, API/SSE contracts and teardown cleanup are
public compatibility boundaries. See the [contract](ecommerce-integration-contract.md).

Next calls Phoenix search server-side. Custom `spree_product_<integer>` citation
IDs are distinct from native Store API v3 product/variant IDs. Search cards are
navigation-only; native detail resolves variants and retains commerce behavior.

## Implemented state and limits

- Technical rename and chunk/keyword search are implemented. Four pinned shared
  skills and two native read-only specialist roles are committed locally.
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
- The local BeamWeaver/ReqLLM replacement is authorized and in progress; the
  legacy runtime remains active until its owning cutover sprint. Live OAuth proof
  is pending; unverified connections cannot serve live requests. RAG redesign
  and Flutter remain future plans. Spree 6 rc4 and native
  SDK 2 rc4 retain release-candidate limits. No defined staging/production VPS,
  deployment, external-provider activation or new semantic-search quality claim.
- Compatibility foundation uses BeamWeaver 1.0.0, ReqLLM 1.29.0 and a project
  ChatModel adapter. Scoped provider registrations and OAuth attempts are
  additive. Official SIWC uses public Responses, not a Codex backend endpoint.
  Portable compaction/serialization is distinct from the application-owned
  durable scheduling and checkpoint fencing. The additive runtime now stores
  scoped runs, fenced leases/checkpoints and shared admission in PostgreSQL;
  Oban executes and recovers owned work. It remains disabled for public chat
  until the storefront cutover. Active approvals retain conversation ownership
  while releasing execution capacity. Provider permits and monthly reservations
  are independent of best-effort usage telemetry.

[Operations](operations.md) records the bounded local acceptance outcome and
recovery prerequisites. Historical prose is available through Git, not a second
maintained archive or context tree.
