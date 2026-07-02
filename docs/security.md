# Security

Security decisions are part of the architecture, not optional hardening.

## Tenant Isolation

- Every private data path must be tenant scoped.
- Context/query functions must enforce tenant ownership.
- Do not trust tenant IDs supplied by clients without checking the authenticated token scope.
- Future private contexts should accept a trusted `AgenticAssistantPlatformVe.Tenants.Scope` rather than raw tenant IDs from params. Browser/API identity must be resolved to a scope before private data is queried.
- Tenant browser origins are allowlist data for future widget requests. They complement widget tokens, but they do not authenticate server-to-server integrations.

## Organization Isolation

- Organization records are security boundaries for malls, franchises, networks,
  and future organization admins.
- A tenant may belong to many organizations, so organization access must be
  represented by membership rows and not by a single tenant parent column.
- Organization-scoped reads must filter by organization and active
  organization/tenant membership inside context/query functions.
- Organization assistants may search only tenants included in their active
  knowledge scope. Do not turn organization retrieval into global tenant search.
- Browser clients must never authorize cross-tenant retrieval by submitting raw
  tenant IDs. The server must derive allowed tenant IDs from the authenticated
  organization widget token, active organization, active assistant, and active
  knowledge scope.
- Organization widget origins are organization allowlist data. They do not
  authorize tenant widget APIs or server-to-server integrations.
- Public organization widget responses may include safe store display labels
  but must not expose tenant database IDs, organization database IDs,
  connection setting IDs, token prefixes, digests, raw metadata, credentials,
  raw tool payloads, prompts, provider bodies, or hidden reasoning.

## Tokens

- Widget tokens are browser-safe, origin-restricted, and low privilege.
- Integration/admin tokens are server-to-server only.
- Store token digests, not raw tokens.
- Show generated raw tokens only once.
- Use constant-time comparison for token checks.
- Token digests use HMAC-SHA256 with `TOKEN_DIGEST_SECRET`; the secret is a digest pepper, not an API token.
- Token prefixes are for ergonomics and early rejection only. Authorization must still check digest, tenant scope, token type, token scopes, status, expiration, and origin where required.
- Widget token validation must combine an active tenant, active widget token, required widget scope, and a matching active `tenant_origins` entry.

## API Key Types And Scopes

Platform API keys are tenant-scoped credentials for requests into the platform. They are
separate from encrypted e-commerce connection credentials, which the platform uses
for outbound calls to a source store.

| Type | Scopes | Intended use |
| --- | --- | --- |
| `widget` | `widget:chat` | Browser-safe storefront widget access. Requires tenant public ID, bearer token, and allowed origin. |
| `integration` | `integration:catalog:read`, `integration:policies:read`, `integration:live_facts:read`, `integration:catalog:events` | Server-to-server integration access for read endpoints and store-to-platform catalog event callbacks. Not for browser use. |
| `admin` | `admin:tenant:read`, `admin:tenant:write`, `admin:tokens:write` | Server-side admin automation or future internal admin API access. Not for widget or storefront browser use. |

Raw API keys are shown only once at create/rotation time. Persisted records keep
the token prefix, digest, scopes, status, expiration metadata, and timestamps.

## Admin Operations

- `Accounts` users are internal platform operators, not tenant customer accounts.
- Admin access is global and owner-only. The account changeset and database
  constraint reject deprecated `admin` and `viewer` roles.
- Admin session tokens are random, hashed before storage, expiring, and deleted on logout.
- Disabled or non-owner operators cannot authenticate or keep using existing
  sessions because login and session lookup require an active owner.
- The `/admin` LiveView surface must use owner-only authenticated live sessions
  and tenant-aware context calls.
- Owner mutations must write audit events with sanitized metadata.
- Raw generated API keys may be rendered only in the immediate creation or rotation response. They must not be persisted, flashed, placed in URLs, stored in sessions, logged, audited, or shown again after remount/navigation.
- Integration/admin token creation in the browser is owner-only and is treated as a one-time operator secret handoff for server-to-server use, not a widget exposure.
- Admin operational summaries must not render full long-lived transcripts, raw prompts, provider payloads, e-commerce credentials, token digests, or raw tokens.
- The chat-session audit currently renders only the last ten stored sanitized
  messages, and turn audit may render bounded stored sanitized context plus
  safe structural prompt-manifest metadata for debugging. Sanitized content is
  still retained only by the configured short retention policy and is never
  raw unsanitized customer text.

The complete pre-Phase 51 authorization, tenant-boundary, mutation, and evidence
inventory is in `docs/admin-phase-51-contract-baseline.md`. That document is a
historical characterization baseline; Phase 51 Sprint 2 replaced its
multi-role access with server-enforced owner-only access.

Phase 51 must also correct current evidence labels that imply an exact provider
body or raw prompt preview. Sanitized attempt I/O and prompt manifests are safe
structural projections only. Deterministic prompt contracts, tenant expertise
text, raw provider bodies, hidden reasoning, and credentials must not be
reconstructed from or exposed through those projections.

Phase 51 diagnostic exports are owner-only and tenant-scoped. The export
builder must receive `Tenants.Scope`, use versioned field allowlists, recursively
reject prohibited keys and secret-shaped values, and enforce row, nesting,
date-window, and byte caps before returning content. JSON exports contain
operational summaries only; they do not export message text, transcripts,
prompts, provider bodies, unrestricted metadata, reasoning, credentials, or
tokens. Aggregate CSV must escape formula-leading cells before quoting.

Download responses must use safe attachment filenames and content types, set
`Cache-Control: no-store`, disable MIME sniffing, and avoid referrer leakage.
The controller must record a content-free audit event before sending a
successful export. Audit and logs may contain export kind, tenant scope, a
canonical filter hash, row count, and result only. They must never contain the
download body or a source map used to build it. Cross-tenant resources return a
generic not-found response without evidence content.

Attempt comparison and investigation return state are also security boundaries.
Comparison receives only allowlisted operational fields and at most three
tenant-owned attempts. Return targets must be relative internal admin paths
from an explicit destination allowlist. External URLs, protocol-relative URLs,
malformed values, and paths for another tenant must fall back to the canonical
tenant workspace.

## Widget API Boundary

- Direct widget API routes require `Authorization: Bearer <widget_token>`, `tenant_public_id`, and a browser `Origin` header.
- Iframe widget API calls originate from the platform iframe origin, so they must include the effective storefront origin in `X-Widget-Parent-Origin`. The value must come from the iframe `postMessage` event origin and must validate against `tenant_origins`.
- Widget CORS is tenant allowlist based. Do not use wildcard origins for widget traffic.
- Widget auth resolves the request into a trusted tenant scope before `Chat` context functions run.
- Widget routes return safe JSON errors that do not reveal token, digest, origin, or tenant internals.
- Public widget endpoints use Hammer rate limits keyed by tenant, origin, IP, and session where applicable.
- Over-limit widget requests return `429 Too Many Requests` with `Retry-After`.
- Widget session IDs are opaque public IDs. Do not expose database IDs to browser clients.
- The iframe loader must never place raw widget tokens in URLs. Tokens may appear only in the storefront snippet as public low-privilege widget credentials and are passed to the iframe through `postMessage`.
- Widget frame responses use a dedicated frame surface and CSP `frame-ancestors` instead of the normal browser app shell. Storefront CSS and widget CSS are isolated by the iframe boundary. The frame allows platform-controlled inline styles only for sanitized runtime theming; scripts remain self-only.
- Widget public config may expose only presentation settings: enabled state, position, color, labels, welcome copy, prompts, locale, tone, and safe avatar URL.
- Workflow contracts, route lists, tenant expertise text, provider prompts, and
  read-only tool payloads remain server-owned and are not exposed through public
  widget config.

Organization widget routes are a separate boundary from tenant widget routes.
They require an organization public ID, an organization widget token, an allowed
organization origin, an active organization, an active organization assistant,
and enabled organization widget settings before an assistant runtime scope can
reach `Chat` or `RAG`. Organization widget credentials are browser-safe only for
their organization widget scope; they must not authenticate tenant widget APIs,
integration APIs, admin APIs, or e-commerce source APIs.

## Message Data

- Do not store permanent full transcripts by default.
- Store recent redacted message text for 7 days maximum by default.
- Redact obvious emails, phone-like values, bearer/widget tokens, and secret assignments before storing recent messages.
- Keep summaries, ratings, usage metrics, and retrieval traces longer.
- Never log raw prompts, customer messages, provider keys, e-commerce credentials, widget tokens, integration/admin tokens, or session tokens.
- Retention workers may delete expired recent messages and stale sessions, but
  must preserve safe summaries, usage rollups, LLM attempt metadata, and audit
  records unless a later retention plan explicitly changes those policies.

## AgentMemory Boundary

- Phase 48 `AgentMemory` consumes only redacted chat messages and safe derived
  events from completed turns. It must not consume raw browser message text,
  raw prompts, provider request bodies, provider response bodies, hidden
  reasoning, credentials, authorization headers, widget tokens, integration
  tokens, admin tokens, session tokens, or raw e-commerce credentials.
- Accepted memory remains app-owned and tenant-scoped in the platform Postgres
  database. Do not add Honcho or any other external memory service as a runtime
  dependency for this phase.
- Memory derivation, validation, summary, dream/consolidation, and context
  assembly attempts may store safe metadata and sanitized structured outputs
  only: tenant/session identifiers, source ranges, hashes, provider/model,
  status, token estimates, schema hashes, output hashes, and safe error classes.
- LLM-backed memory derivation and semantic validation use the shared
  `LLM.AttemptRuntime`, so contract-failure retry/fallback metadata may be
  stored only through the `ReasoningAttempts` safe-metadata allowlist. Summary
  and dream attempts remain local deterministic for now and must not introduce
  provider cost or provider payload storage.
- Planner attempts may emit non-persistent annotations, but they must not be
  able to directly persist durable facts, peer cards, summaries, commitments,
  conversation goals, or unresolved memory fields.
- `AgentMemory` tables that contain redacted conversational evidence must carry
  explicit retention metadata. Longer-lived memory products must be summaries,
  validated conclusions, peer-card entries, usage metrics, or other safe
  derived records with source provenance.
- Context manifests may record which memory layers were injected and their token
  estimates, but must not store raw prompts, raw transcripts, provider payloads,
  credentials, or hidden reasoning.
- Memory telemetry and admin/debug surfaces must be allowlisted and
  tenant-aware. They may expose safe counts, statuses, source ranges, summaries,
  and sanitized rejected-candidate reasons; they must not become raw transcript
  or prompt viewers.

## Agentic Workflow Policy Boundary

- Workflow artifacts may declare context, memory, retrieval, organization
  scope, manifest projection, and workflow-state policy only as safe metadata.
  They must not contain raw prompts, raw messages, raw transcripts, provider
  payloads, tool payloads, credentials, tokens, authorization headers, token
  digests, hidden reasoning, or unrestricted customer content.
- Workflow artifacts must not authorize retrieval scope expansion. Tenant IDs,
  tenant public IDs, allowed-tenant lists, and global tenant search are derived
  only from trusted runtime scope and active organization knowledge scopes.
- Durable AgentMemory writes remain on the completed-safe-turn AgentMemory
  ingestion, reasoning, validation, and acceptance path. Phase 63 workflow
  policy keeps `memory_write_executable` false in compiled and trace metadata.
- Tool grants remain subordinate to retrieval policy. A read-only catalog tool
  grant is executable in the shadow runtime only when the compiled retrieval
  policy still derives scope from trusted runtime state.
- Safe workflow traces may expose bounded refs, enum decisions, counts, hashes,
  status labels, selected node/edge IDs, and policy refs. They must not expose
  prompt bodies, raw context, raw queries, tenant database IDs, tool arguments,
  tool results, provider bodies, credentials, tokens, or hidden reasoning.

## LLM Boundary

- Controllers, `Chat`, jobs, and future RAG modules must call platform-owned `AgenticAssistantPlatformVe.LLM` contracts, not provider SDKs directly.
- `OPENROUTER_API_KEY` is server-only runtime configuration. It must never be exposed to widget clients, LiveView assigns, rendered HTML, JavaScript payloads, logs, telemetry, errors, or persisted metadata.
- Provider prompts, provider request bodies, provider response bodies, and provider keys must not be persisted.
- LLM attempts may store safe metadata only: provider, model, status, attempt number, input hash, input message count, latency, token estimates, cost estimates, error type, and sanitized error text.
- `LLM.AttemptPlan` and `LLM.AttemptRuntime` own shared retry/fallback
  decisions for strict structured-output phases and AgentMemory specialist LLM
  calls. Stored metadata may include execution mode, route id, selected
  provider/model, retry policy, route retry index, fallback reason, strict
  response-format proof, tool-call proof, and normalized contract-failure
  labels. It must not include prompts, raw messages, request bodies, response
  bodies, headers, credentials, tokens, provider reasoning, or provider payloads.
- Strict response-format attempts and tool-call attempts are distinct audit
  modes. A strict planner/final/memory attempt may use `response_format` and
  post-response contract validation. A tool-call attempt may use provider tools
  and tool choice, but must not be treated as a strict response-format attempt
  unless a future plan explicitly designs that contract.
- Sanitized structured-output audit rows may store validated/redacted planner
  and final-answer JSON for seven days only. They must be tenant-scoped,
  size-bounded, and pruned completely; raw provider envelopes, prompts,
  credentials, hidden reasoning, and raw customer text remain forbidden.
- Multi-phase turns must rebuild each provider request from canonical app-owned
  state. Durable workflow-step rows may store only bounded safe classifications,
  step status, selected route, safe tool names, and error classes; they must not
  duplicate raw customer text, prompts, planner prose, tool arguments, or raw
  tool results.
- Retry uses the same compact in-memory request for bounded transient failures. Do not call fallback agents that reread larger context.
- Assistant responses must not invent live stock, prices, delivery times, refunds, guarantees, or store policy facts that are not present in grounded context.
- Widget API errors for LLM failures must use safe public codes such as `assistant_unavailable` without provider details.
- Streaming widget responses must expose only safe SSE events: start, deltas, tool-call progress, completion, and public errors. Mid-stream provider errors must not expose provider internals, raw prompts, raw provider payloads, or keys.
- AgentMemory context assembly works only on redacted recent messages, accepted
  memory products, safe tool outcomes, and compact tenant-scoped summaries. It
  must not persist raw prompts or raw transcripts.
- Required long-session summarization and context assembly are part of the live
  turn correctness path when token thresholds are crossed. A failed required
  AgentMemory reasoning attempt returns a retryable public-safe failure or uses
  deterministic safe trimming when the contract allows it; normal runtime does
  not rely on background pre-warming jobs for correctness.
- Durable AgentMemory summaries are tenant-scoped records. They may store
  compact redacted context, source ranges/counts, token estimates,
  provider/model metadata, and safe status metadata only.
- LLM-backed AgentMemory summary, derivation, validation, and dream attempts
  should default to the lowest reasoning level that satisfies the contract,
  escalate only for rare repair or high-risk sessions, and never persist
  provider reasoning content.
- Reasoning content must not be returned to clients or persisted. OpenRouter reasoning is configured with excluded reasoning content by default.
- Staging live LLM QA must remain opt-in and capped. Fake/demo responses remain
  the default staging smoke path, and live QA must stop on the first provider
  auth, quota, timeout, or configuration failure.
- Assistant evaluation and staging reports may expose `attempt_runtime_review`,
  per-case `attempt_runtime_diagnostics`, `route_diagnostics`, and latest
  AgentMemory reasoning-attempt diagnostics. These reports must remain
  allowlisted operational summaries and must not print raw prompts, raw
  transcripts, provider bodies, authorization headers, widget tokens,
  integration/admin tokens, provider keys, or hidden reasoning.
- Tenant assistant expertise is bounded structured operator input. It must not
  become an unrestricted prompt editor or a bypass for the global system
  contract, tenant scoping, grounding, or read-only policy.
- Tenant assistant expertise fields are store guidance only: store domain,
  customer segments, jobs to be done, customer language, selection dimensions,
  disambiguation policy, and niche boundaries. Exact product names, SKUs,
  prices, stock, compatibility facts, credentials, provider behavior, and
  generic safety rules belong to catalog/RAG/live facts or deterministic global
  contracts, not tenant expertise.
- Tool-enabled chat may call only allowlisted read-only tools through Phoenix
  execution. Raw tool arguments, raw tool results, prompts, and provider
  internals must not be returned to widget clients, rendered in admin pages, or
  written to logs, telemetry, or audit metadata.

### Phase 50 Prompt Manifest Safety

Phase 50 makes prompt-layer persistence explicit. The app may classify prompt
inputs as `stable`, `context`, or `volatile`, but those classifications do not
permit raw prompt persistence. Prompt manifests, context manifests,
reasoning-attempt rows, audit metadata, usage events, telemetry, admin views,
and evaluation reports may store only safe metadata: layer ID, owner, phase,
role, format, tier, version, token estimate, content hash, input hash, source
reference, selected/omitted reason, model route, retry label, and safe status
counts.

The following remain forbidden in persisted prompt or attempt metadata:

- Raw prompt content.
- Raw customer messages or permanent full transcripts.
- Raw provider request bodies, response bodies, envelopes, or hidden reasoning.
- Raw tool arguments, raw tool results, or unredacted e-commerce payloads.
- Widget, integration, admin, provider, session, bearer, or authorization
  tokens.
- Tenant credentials, token digests, secrets, headers, cookies, or raw errors.

Deterministic prompt layers are server-owned contracts and context. They must
not be exposed to browser widget config, LiveView assigns, rendered HTML,
JavaScript payloads, logs, telemetry, or public API errors. Non-deterministic
model outputs must be validated, redacted, bounded, and stored only through
allowlisted structured-output retention policies.

## RAG Boundary

- RAG retrieval must require a trusted tenant scope and filter by tenant at the context/query layer.
- Organization RAG retrieval must require a trusted assistant runtime scope and
  filter by the active tenant IDs in that assistant's knowledge scope at the
  context/query layer.
- Retrieval traces may store query hashes, bounded redacted query text, retrieval mode, scores, citation keys, external product IDs, and safe citation metadata.
- Retrieval traces must not store raw prompts, unredacted customer messages, provider request/response bodies, widget tokens, integration/admin tokens, provider keys, or raw e-commerce credentials.
- Product citations exposed to the widget may include browser-safe product titles, URLs, images, and confirmed live-fact fields.
- Product citations must not expose internal citation keys, retrieval ranks, database IDs, tenant database IDs, connection setting IDs, raw metadata, provider internals, or secrets.
- Server-side storefront search uses a platform `integration` token with
  `integration:catalog:read`. It is for the Next.js server only, is not in the
  widget CORS path, and must not expose the raw token to browsers, rendered
  HTML, JavaScript payloads, logs, telemetry, or public API errors.
- Server-side storefront search responses may expose only browser-safe product
  fields and retrieval mode. They must not expose database IDs, tenant database
  IDs, connection setting IDs, raw metadata, prompts, provider internals, token
  prefixes/digests, or credentials.
- The final answer presentation contract may use internal citation keys while the
  the platform validates the model decision, but the widget receives only selected
  ordered public cards plus `none`, `related`, or `recommended` display mode.
- Product and chunk embeddings are derived, rebuildable data. They must remain tenant-scoped and should be regenerated if the embedding model or dimension changes.
- `rag_chunks` may store compact product-derived content, content hashes, safe metadata, full-text vectors, and embeddings. It must not store raw e-commerce credentials, provider payloads, widget tokens, integration/admin tokens, or unredacted chat transcripts.
- Retrieval cache keys must include tenant identity, query hash, embedding model, top-k, and an index version so cached results cannot cross tenants or survive relevant chunk changes.
- The deterministic local hash embedding provider must not call external network APIs. Bumblebee model setup may download model artifacts only when explicitly enabled by runtime configuration; inference remains local.

## Usage And Observability

- Usage events and daily rollups may store tenant IDs, public IDs, counts,
  token counts, cost estimates, provider/model names, statuses, latency, and
  safe error categories.
- Usage events and daily rollups must not store raw prompts, raw provider
  payloads, raw customer messages, widget tokens, integration tokens, admin
  tokens, provider keys, e-commerce credentials, session tokens, or unredacted
  transcripts.
- Telemetry metadata must be allowlisted or scrubbed before emission. Do not
  emit raw params, headers, request bodies, response bodies, prompts, messages,
  tokens, credentials, cookies, or provider payloads.
- Sentry must use `before_send` and request-body scrubbing before being enabled
  in staging or production. `SENTRY_DSN` controls whether events are sent.
- Admin operation views may render aggregate usage, RAG health, retention
  backlog, and safe failure categories only. They must not become transcript,
  prompt, token, credential, or raw log viewers.

## E-Commerce Contract

The MVP e-commerce contract is read-only. Cart, checkout, order, and support-handoff mutations require a later contract version and explicit review.

Platform outbound e-commerce requests use server-only integration credentials. These credentials must not be exposed to browser chat, LiveView assigns, rendered HTML, JavaScript payloads, logs, telemetry, or errors.

`POST /agentic-assistant-platform/v1/live-facts` is a read-only query endpoint for volatile facts such as stock, price, available quantity, purchasability, and availability. It must not mutate cart, checkout, order, product, or support state.

The platform should query live facts only for a bounded set of selected products, currently at most 5. Browser widget traffic cannot supply or see the integration token. Live-facts enrichment resolves credentials server-side from a tenant-scoped connection setting.

`get_live_facts` tool execution follows the same rule: only a trusted
server-side connection setting may authorize the read, and the model receives
only bounded public facts.

Persisted e-commerce connection settings store provider/base URL metadata, safe credential hints, and encrypted outbound credentials. They must not store raw outbound provider tokens, API keys, passwords, or secrets in settings or metadata. Public context reads and admin LiveView assigns must redact encrypted credential fields.

Admin-enqueued catalog sync resolves credentials server-side from encrypted connection settings. `settings.runtime_env_var` remains an explicit external-provider compatibility fallback only; the variable name may be stored, but the raw provider token must stay in environment configuration or a secret manager and must not be stored in Oban args.

Catalog product sync uses soft deletion for products that disappear from a successful full sync. Failed or partial syncs must not soft-delete unseen products.

Inbound e-commerce webhooks use a separate platform-owned `integration` API key with
`integration:catalog:events`. The platform resolves tenant identity from the token
digest, requires `X-Idempotency-Key`, requires a fresh
`X-Agentic-Assistant-Platform-Timestamp`, and stores only sanitized event metadata. Webhook
payloads are signals; product-updated processing fetches current product data
server-side through the encrypted e-commerce connection credential. Payload
`source_store_id` is a non-secret source reference used with the provider/source
name to resolve exactly one active tenant-owned connection. Webhook payloads,
event metadata, Oban args, admin pages, and logs must not contain raw bearer
tokens, API keys, credentials, carts, orders, or customer data.
