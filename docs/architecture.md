# Architecture and current state

## Ownership

| Repository | Authority |
| --- | --- |
| `spree_store_ve` | Rails commerce/admin/API, native catalog and variant IDs, media, money, fiscal records |
| `spree-storefront-FE` | Next public storefront and PDF presentation; server-side commerce/search adapters |
| `agentic_assistant_platform_ve` | Phoenix assistant/chat/search/widget, scoped derived knowledge, native agents and diagnostics |

Resolve independent repositories from the umbrella or maintained worktrees;
relative sibling paths inside an isolated worktree may not contain all three.
`spree_store_ve/docs/agent-context.md` owns the wider commerce map. Each repository owns
its AGENTS, `.codex` configuration, skill selection and verification gates.

The platform is a private SaaS boundary. Keep retired Rails public storefront,
Python inference sidecar and AGPL builder retired. Generic third-party skill
examples do not authorize adding their frameworks, services or dependencies.

## Domain and trust model

- Core contexts: `Accounts`, `Tenants`, `ApiKeys`, `Chat`, `AgentRuntime`, `RAG`, `Usage`,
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
RAG chunks, native runs/checkpoints/dispatches, allowance reservations, usage and audit records.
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
Bypass provide isolated test boundaries. Native inference admission owns every
actual send, operational budgets and conservative financial settlement.
BeamWeaver manages the model/tool loop through the project ReqLLM bridge.
Accepted memory is durable and scoped in PostgreSQL. See [workflows](workflows.md).

## Browser boundaries

Phoenix LiveView owns the internal admin UI. The storefront widget is a small
loader plus platform-hosted iframe: parent CSS/context cannot grant private
access. Widget token/origin checks, API/SSE contracts and teardown cleanup are
public compatibility boundaries. The separate private admin frame pins one configured
Rails HTTPS parent, uses one-use bootstrap proofs over exact-origin/source
postMessage, and holds its assistant capability only in frame memory. Platform
owners inspect scoped runs through `/admin/agent-runs`; merchants require current
native trace permission for their exact tenant/store. See the
[contract](ecommerce-integration-contract.md).

Next calls Phoenix search server-side. Custom `spree_product_<integer>` citation
IDs are distinct from native Store API v3 product/variant IDs. Search cards are
navigation-only; native detail resolves variants and retains commerce behavior.

## Implemented state and limits

- Technical rename and chunk/keyword search are implemented. Four named native
  project roles select seven pinned upstream skill bundles plus the project-owned
  runtime-contract skill. Frontend may edit exact assigned authorized UI; planning
  and three advisors remain read-only. Main owns decisions/config/engine/browser/
  state/release and final acceptance; at most two helpers run concurrently. Actual
  native role/model/effort/local-skill and image-open evidence is required; parsed
  configuration alone proves neither.
  See the [agent guide](../AGENTS.md) and
  [visual review workflow](operations.md#project-agent-and-visual-review-checks).
- The storefront cutover uses one immutable BeamWeaver profile, fenced native
  runs/checkpoints, strict catalog evidence and compatible Chat/widget entrypoints.
  Legacy LLM orchestration, provider parsers, builder/compiler, assignment/eval
  controls, model probes, obsolete tables and diagnostic exports are retired.
- Native background memory derivation/acceptance shares the same provider,
  admission, fencing and financial boundary. Deterministic summaries and scoped
  accepted memory remain; expired sources cannot promote new derived content.
- Provider connections and completed exact profile proofs are separate evidence.
  Official Sign in with ChatGPT uses public Responses. Unverified OAuth connections
  remain disabled; commercial eligibility and actual model/reasoning availability
  are external gates. Owner-requested durable renewal clears old proofs and
  requires fresh exact-profile verification; idle readiness expires automatically.
  Explicit API keys and owner-enabled OpenRouter use the same
  application boundary without borrowing another owner's credentials or funds.
- Scoped diagnostics project native runs and actual sends. Usage/cost retain
  unknowns and coverage. Durable usage jobs cannot undo the financial ledger.
- The built-in admin profile uses native BeamWeaver planning, foreground read-only
  children and per-call review. Per-staff Spree OAuth/PKCE and current native
  authorization bind every protected read, turn and tool to its store and tenant.
  Exact single-use approvals and durable effect holds protect qualified MCP writes.
  The private frame and owner/merchant trace projections capture only bounded,
  scrubbed first-party content. Copies inherit the earliest source expiry; pruning
  preserves native effect receipts, financial liabilities and accepted safe memory.
  Native Rails dashboard mounting and two-node 55-root capacity are validated
  locally with synthetic inference. Saved OAuth completed exact Luna/low and
  Sol/medium proofs, grounded widget retrieval and native MCP product reads locally
  on 2026-10-24; actual provider capacity remains unverified.
- RAG redesign and Flutter remain future work. Spree 6 rc4 and native SDK 2 rc4
  retain release-candidate limits. No staging/production VPS, deployment,
  external-provider throughput SLA or new semantic-search quality claim exists.

[Operations](operations.md) records bounded local evidence and recovery prerequisites.
Historical prose remains in Git; no maintained archive or extra context tree exists.
