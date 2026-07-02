# Architecture

`AgenticAssistantPlatformVe` is the current Phoenix runtime for **Agentic Assistant Platform
VE**, a private multi-tenant agentic assistant platform for Venezuela. The MVP
is focused on e-commerce because the first workflows are product discovery,
stock/price facts, store policies, recommendations, and custom store APIs.

The product name is broader than e-commerce so the core can support future
verticals without another product rebrand. Keep reusable concerns in core
platform contexts and isolate e-commerce code under explicit contexts.

The OTP app name is `agentic_assistant_platform_ve`; the Elixir namespace
remains `AgenticAssistantPlatformVe` until the namespace sprint completes. See
`docs/platform-rebrand.md` for the technical rename gate.

Phase 55 changes the technical namespace to `agentic_assistant_platform_ve` /
`AgenticAssistantPlatformVe` and removes old public `AgenticAssistantPlatform` / `chv` names
without aliases while the system is still development/staging-only. Staging
coordination includes Spree Store VE so the storefront widget and read-only
e-commerce contract move together. The target public contract uses
`window.AgenticAssistantPlatformVeWidget`, `aapv:*` browser event/storage names,
`.aapv-*` DOM/CSS hooks, `/agentic-assistant-platform/v1/*`, and
`X-Agentic-Assistant-Platform-Timestamp`.

## Core Boundaries

- `Accounts`: internal operators and admin authentication.
- `Organizations`: malls, franchises, networks, allowed organization origins,
  and many-to-many organization/tenant membership.
- `Tenants`: tenant records, status, tiers, origins, and settings.
- `ApiKeys`: widget keys, integration/admin keys, scopes, digests, rotation, and revocation.
- `Widget`: tenant-scoped storefront widget settings, public config projection, iframe runtime contract, and install snippet support.
- `Assistants`: role-specific agentic assistants, bounded expertise profiles,
  and explicit knowledge scopes.
- `Chat`: sessions, recent redacted messages, summaries, response lifecycle.
- `LLM`: provider routing, model catalog, usage normalization, cost accounting.
- `RAG`: retrieval, grounding traces, prompt context assembly.
- `Usage`: message/token/cost events and daily rollups.
- `Audit`: operator and security events.

## Phase 54 Organization Architecture

Phase 54 introduces the organization model that lets a tenant belong to many
groups, such as both a mall and a franchise. Organization membership must use an
explicit join table; do not add `tenants.organization_id`.

Agentic assistants are role-specific. The current storefront assistant maps to a
tenant e-commerce assistant. Organization assistants use explicit knowledge
scopes that list the tenant catalogs they may search. Cross-tenant retrieval is
allowed only through those active knowledge scopes, and live facts are still
resolved from each product's owning e-commerce connection.

Phase 54 architecture references:

- `docs/platform-rebrand.md`
- `docs/organization-tenant-model.md`
- `docs/db-architecture-v1.md`
- `docs/diagrams/phase-54/`

## Phase 63 Workflow Context Policy

Phase 63 makes context assembly, AgentMemory participation, recent-message
windows, compaction, RAG retrieval, organization knowledge scope, manifest
projection, and workflow state explicit workflow policy. The policy is
graph-visible metadata for validation, admin preview, simulation, evals, and
the shadow runtime. It is not prompt prose and it is not runtime authority for
tenant expansion.

`AgenticWorkflows.ContextPolicy` normalizes the committed sidecar and compiled
workflow policy shape into safe workflow-version metadata. The shadow runtime
compiler stores the normalized aggregate on
`AgenticWorkflows.Runtime.CompiledWorkflow` and exposes safe trace keys such as
`context_policy_ref`, `memory_write_executable`, `selected_memory_layers`,
`retrieval_scope_mode`, `retrieval_top_k`, `organization_scope_mode`, and
`prompt_content_visibility`.

Live chat still uses the current `planned_tool_answer` runtime path. Phase 63
does not route storefront chat through persisted workflow assignments, does not
call RAG or AgentMemory from the generic graph engine, and does not authorize
durable memory writes from workflow artifacts.

## Phase 51 Admin Baseline

The pre-redesign route, read, mutation, role, tenant-scope, evidence, and
pagination contract is recorded in
`docs/admin-phase-51-contract-baseline.md`. Treat that document as the
characterization baseline for Phase 51. Later Sprints may deliberately replace
the current routes and role branches, but they must preserve context-enforced
tenant isolation, safe evidence projections, audit coverage, and the public
widget/read-only e-commerce contracts.

## E-Commerce Boundaries

- `Ecommerce`: framework-neutral integration behaviours and connection settings.
- `Catalog`: derived product documents, embeddings, sync jobs, and retrieval fields.
- `EcommerceIntegrations`: adapter modules for custom e-commerce APIs, including Spree Store VE as the first example.

The current `Ecommerce` boundary is outbound-only and read-only. It normalizes provider payloads into platform-owned structs for health, profile, product pages, product detail, policies, and live facts. Provider-specific adapters can be added later under `EcommerceIntegrations` without changing the platform-facing behaviour.

The `Integrations` boundary owns inbound store-to-platform webhook events. It accepts
small authenticated catalog signals, infers tenant identity from platform integration
API keys, enforces idempotency and timestamp freshness, persists sanitized event
state, and delegates catalog work to Oban. It does not trust webhook payloads as
catalog writes.

The current `Catalog` boundary stores product-only derived read models. It keeps searchable text, product URLs for citations, checksums, metadata, sync runs, soft deletion state, tenant-scoped product identity, and nullable legacy product embeddings. It does not own the operational catalog; e-commerce systems remain the source of truth. Admin sync controls are intentionally narrow and enqueue known jobs only. Store policies, public API sync controls, and e-commerce mutations are deferred to later phases.

Phase 56 makes this ownership explicit for Spree Store VE. Rails/Spree remains
the source of truth for product admin, media management, VES/reference price
calculation, stock, carts, checkout, payment proof, fiscal documents, and order
state. Phoenix may persist only the derived catalog fields needed for search,
RAG, public citations, and safe storefront search responses. Any field copied
into `Catalog` must be treated as stale until the next sync or live-facts call,
and Phoenix must not mutate Rails commerce state.

## API Strategy

Use REST JSON v1 for public and server-to-server APIs. GraphQL is deferred because chat, sync, live facts, and webhook workflows map cleanly to REST resources and REST is easier for custom e-commerce integrations.

Browser chat identity uses:

- `tenant_public_id`
- widget token
- request `Origin`
- anonymous `session_id`

The current widget API exposes public config, session start/resume, synchronous user-message submit, and SSE streaming submit routes under `/api/v1/widget`. Requests must pass widget token verification and tenant-origin validation before a trusted tenant scope reaches the `Widget` or `Chat` contexts.

Future organization widget identity uses an organization public ID, an
organization widget token, the effective parent browser origin, and a
server-derived assistant runtime scope. Organization widget traffic must not
reuse tenant widget tokens to impersonate tenant widgets.

The storefront embed uses `/widget/v1/embed.js` to inject a platform-hosted iframe from `/widget/v1/frame`. The raw widget token is never placed in iframe URLs. The loader passes the public low-privilege widget token to the iframe through `postMessage`, and iframe API calls include the effective parent storefront origin through `X-Widget-Parent-Origin` so existing tenant-origin checks continue to validate the actual storefront origin.

## Frontend And Widget Runtime Architecture

Phoenix remains the frontend integration authority for app and admin surfaces:
assets are built through the existing Phoenix esbuild and Tailwind pipeline
unless a later plan explicitly changes that. The widget is intentionally a
small embeddable browser runtime, not a separate frontend application.

The widget has two public browser entrypoints:

- `assets/js/widget_loader.*` builds to `/widget/v1/embed.js` and owns host-page
  iframe injection, placement, viewport messages, route-change detection,
  lifecycle cleanup, and the small `window.AgenticAssistantPlatformVeWidget` public API.
- `assets/js/widget_frame.*` builds to the iframe bundle and owns widget state,
  public API calls, SSE parsing, rendering, local storage, retry behavior,
  session recovery, and parent-frame protocol handling.

Use `typescript-production-engineering` for frontend architecture and JS/TS
refactors. Large widget changes should be behavior-preserving: first inventory
public contracts and add characterization coverage, then extract modules around
stable seams such as config parsing, postMessage protocol, API/SSE transport,
state transitions, rendering, storage, placement, and lifecycle effects.
TypeScript is preferred for new or meaningfully refactored browser modules, but
the migration should be incremental and continue to produce the same public
bundle filenames.

The widget public contract includes script data attributes, iframe path, global
API name, postMessage event names, localStorage keys, DOM/CSS hooks used by
tests, API payloads, public error codes, and SSE event names. Do not change
those contracts as part of internal refactors unless the change is explicitly
planned with compatibility and staging QA.

Phase 55 is the explicit contract-change phase. It does not keep old public
aliases; tests and staging snippets should assert the renamed contract.

Current widget contract inventory:

- Public bundle paths stay `/widget/v1/embed.js` and `/assets/js/widget_frame.js`.
  Source entrypoints are TypeScript under `assets/js/`, but deploy output keeps
  the existing JavaScript filenames.
- Embed script attributes consumed by the loader include
  `data-tenant-public-id`, `data-widget-token`, `data-platform-origin`,
  `data-frame-path`, `data-z-index`, `data-title`,
  `data-clearance-selector`, `data-protected-content-selector`, and
  `data-clearance-policy`.
- The loader owns `window.AgenticAssistantPlatformVeWidget` with `matches`, `isMounted`,
  `refresh`, `open`, `close`, and `destroy`.
- Parent/frame protocol event names are `aapv:ready`, `aapv:init`,
  `aapv:resize`, `aapv:viewport`, `aapv:page`, `aapv:visibility`, `aapv:open`,
  and `aapv:close`. Host route-change refresh uses
  `aapv:location-change`.
- Storage keys are scoped as `aapv:session:<tenant_public_id>:<origin>`,
  `aapv:config:<tenant_public_id>:<origin>`, and
  `aapv:ui:<tenant_public_id>:<origin>`.
- Public widget API paths are `/api/v1/widget/config`,
  `/api/v1/widget/sessions`, `/api/v1/widget/sessions/:id`,
  `/api/v1/widget/sessions/:id/messages`,
  `/api/v1/widget/sessions/:id/messages/stream`,
  `/api/v1/widget/sessions/:id/turns/stream`, and
  `/api/v1/widget/sessions/:id/turns/:turn_id/retry/stream`.
- Public SSE event names are `message_started`, `tool_call`, `delta`,
  `completed`, and `error`.
- Public error codes include local widget limits such as `rate_limited` and
  `session_snapshot_rate_limited`, plus assistant/provider states such as
  `assistant_rate_limited`, `assistant_capacity_limited`,
  `assistant_budget_exceeded`, and `assistant_unavailable`.
- Browser QA and host integration rely on `.aapv-*` CSS classes, `data-action`
  controls, product image fallback roles, and the iframe container id
  `aapv-widget-iframe-container`.

The iframe boundary is the primary style and token isolation mechanism.
Browser-side code must not expose admin/integration credentials, provider
prompts, route configuration, tenant expertise text, raw customer messages,
authorization headers, or raw provider errors. Parent `postMessage` data must
be origin-checked and treated as layout/page context only.

User-message submit stores the redacted user message, calls the internal `LLM`
boundary, stores a bounded assistant message, and returns the assistant response
synchronously or through safe SSE events.

Assistant prompting now has four explicit layers:

1. The global system contract owns shared truthfulness, plain-text, language,
   and read-only rules.
2. A tenant assistant expertise profile may add bounded store-specific decision
   guidance such as customer segments, jobs to be done, customer language,
   selection dimensions, disambiguation policy, and niche boundaries.
3. RAG injects tenant-scoped catalog grounding before the first provider call.
4. Workflow contracts decide whether the turn is a direct one-step answer or a
   planned answer. Planned answers let the planner choose catalog discovery via
   `search_products`; the platform performs post-search live-fact enrichment
   deterministically server-side and sends the merged candidate set to the
   terminal strict JSON answer.

The tenant profile is structured store guidance, not an unrestricted prompt
editor. It should not repeat global safety rules, provider rules, or credential
handling rules.

Prompt ownership is intentionally split so Phase 28 tenant expertise does not
become prompt stuffing:

| Layer | Owns | Must not own |
| --- | --- | --- |
| Global final-answer contract | Truthfulness, plain text, Spanish response, read-only behavior, product-card rules, no invented facts. | Store-specific buyer/job heuristics. |
| Planner contract | Tool planning, query normalization, when catalog discovery is required, planner JSON output. | Product facts or final answer prose. |
| Tenant expertise | Store domain, customer segments, jobs to be done, customer language, selection dimensions, disambiguation policy, niche boundaries. | Generic safety, provider behavior, credentials, exact products, SKUs, stock, prices, or policy facts. |
| RAG/live facts | Tenant-scoped product names, SKUs, descriptions, categories, prices, stock, reference rates, compatibility facts present in data. | Store-wide behavior guidance. |
| AgentMemory context | Redacted session continuity, active intent, known constraints, unresolved questions, commitments, conclusions, negative findings, summaries, and stale-context markers. | Permanent full transcripts, planner-owned memory mutation, raw prompts, or tenant-wide expertise. |

## Phase 50 Prompt Ownership Contract

Phase 50 treats prompts as layered runtime inputs, not as one editable text blob.
The owner of each layer must stay explicit before prompt wording, caching, or
retry behavior changes:

- `stable` layers are deterministic contracts that rarely change during a turn:
  planner contract, tool-orchestrator contract, final-answer contract, schema
  references, read-only e-commerce policy, product-card policy, and global
  assistant voice. They are candidates for future provider prompt-cache hints,
  but the app must still build them through platform-owned modules.
- `context` layers are deterministic tenant/session inputs selected for the
  current turn: tenant expertise, AgentMemory summaries and observations,
  older-context recall, RAG citations, live facts, and safe tool evidence. They
  may change as tenant settings, memory, retrieval, or tool results change.
- `volatile` layers are deterministic but turn-specific runtime state: latest
  redacted user message, bounded recent transcript, planner stage, workflow
  state, evidence-review state, terminal-decision state, retry metadata, and
  tool-loop summaries.
- Model outputs are non-deterministic responses constrained by strict schemas,
  tool-call contracts, post-response validation, grounding checks, and retry
  policy. They are not prompt layers and must never become persisted prompt
  content.

Prompt language policy is explicit and carried as safe metadata on every prompt
spec:

- Shopper-visible assistant text remains Spanish unless a future
  tenant-language plan explicitly allows another visible language.
- Deterministic prompt contracts are currently written in Spanish so business
  and e-commerce policy stays close to the shopper-visible behavior.
- Strict JSON schema field names and machine-facing identifiers stay in English
  when that improves validation precision and provider interoperability.
- XML section tags use the current stable Spanish snake_case convention; do not
  mix ad hoc English XML tags into prompt prose.
- Tenant expertise can guide Spanish domain vocabulary and customer phrasing,
  but it must not override global truthfulness, read-only e-commerce,
  grounding, token, credential, or prompt-storage rules.
- Tool names, schema fields, provider jargon, hidden reasoning labels, XML/JSON
  instructions, SKUs, internal IDs, and prompt metadata are internal. They must
  not be presented as shopper-visible answer text.

Prompt manifests are operational metadata only. They may store layer IDs,
versions, roles, phases, owners, token estimates, hashes, source references,
selected/omitted reasons, and safe counts. They must not store raw prompt
content, raw customer messages, raw provider request or response bodies, hidden
reasoning, credentials, tokens, authorization headers, or unredacted tool
payloads.

Server-to-server identity uses:

- integration/admin token in `Authorization: Bearer <token>`
- timestamp header and idempotency key
- tenant inferred from token digest

Inbound catalog webhooks live under `/api/v1/integrations/catalog`. They require
an `integration` token scoped to `integration:catalog:events`, a fresh
`X-Agentic-Assistant-Platform-Timestamp`, and `X-Idempotency-Key`. Controllers store the event
and enqueue work, then return `202 Accepted`; e-commerce calls happen in Oban
workers.

## Data Strategy

The platform stores derived, rebuildable product documents for retrieval. E-commerce systems remain the source of truth.

Product sync stores no raw outbound provider token in Oban args, logs, telemetry, or rendered admin data. Persisted e-commerce connection settings keep base URL, provider, status, safe credential hints, settings, metadata, and an encrypted outbound credential field. Public context reads and admin LiveView assigns redact encrypted credentials.

Connection settings may include a non-secret `source_store_id`. Inbound
webhooks use `source + source_store_id` to resolve the correct active
tenant-owned connection without requiring external systems to know platform database
IDs.

Admin-enqueued catalog sync resolves credentials server-side from tenant-scoped connection settings. The preferred path is a source-owned e-commerce token stored encrypted at rest; `settings.runtime_env_var` remains only as an explicit external-provider fallback.

Use live e-commerce calls only for volatile facts such as current stock and price. Do not call the e-commerce API for every stable catalog fact during every chat turn.

Catalog pagination preserves provider pagination context so future sync and retrieval layers can decide whether additional product pages are available.

External store vectors/searchers, including Spree-specific implementations, are optional optimizations. The generic platform path is to sync products through the read-only contract and build platform-owned search/retrieval data. The `RAG` boundary now has a generic `rag_chunks` read model populated from catalog products, Postgres full-text search, 384-dimension `pgvector` chunk embeddings, weighted hybrid scoring, tenant-safe retrieval caching, safe product citations, and retrieval traces.

The deterministic `LocalHash` embedding provider remains the test fallback. The optional Bumblebee/Nx/EXLA provider is the local semantic path for production-like indexing without Python services or external embedding APIs. Model changes remain behind `AgenticAssistantPlatformVe.RAG.Embeddings` behaviours and require chunk reindexing when dimensions or model IDs change.

Do not store permanent full transcripts by default. Store bounded sanitized recent
messages, summaries, usage metrics, retrieval traces, ratings, and audit events.

The current `Chat` boundary stores tenant-scoped sessions with opaque
`chat_sess_...` public IDs and bounded recent sanitized user/assistant messages.
Raw browser-submitted message text is sanitized before persistence, retention
timestamps are explicit, and database IDs are not part of the widget contract.

The current `LLM` boundary uses platform-owned request, message, response, usage,
error, retry, and attempt structs. Phase 21 replaced blended runtime behavior
with explicit workflow contracts. Phase 47 makes `planned_tool_answer` the
canonical public workflow contract while the runtime uses app-owned
`WorkflowState` as the server-side glue between `initial_plan`, optional native
tool orchestration, optional `evidence_review`, optional `terminal_decision`,
and final-answer phases. Supported paid OpenRouter planned routes can run the
bounded planner/tool/evidence-review chain; demo, free, or non-native routes
stay on the same coordinator but degrade to planner-to-final without the
removed structured server-tools branch. Historical `planned_answer` values are
treated only as legacy audit/configuration input normalized to
`planned_tool_answer`.
Phase 49 centralizes provider execution, strict structured-output validation,
bounded same-route retry, and ordered-route fallback in `LLM.AttemptPlan`,
`LLM.AttemptRuntime`, and `LLM.AttemptRetryPolicy`. Chat phases and
AgentMemory specialist calls now share the same contract-failure taxonomy:
retryable failures such as `invalid_json`, `invalid_shape`, and
`missing_required_fields` can consume a small route-local response retry budget
before falling through to the next ordered route. Tool-call attempts remain a
separate execution mode: they may send provider tools/tool choice, but they do
not use strict `response_format` validation in the same request.
Multiple provider calls do not share hidden memory; each phase rebuilds its
request from app-owned state such as the stored sanitized user message, bounded
recent history, the `AgentMemory.ContextAssembler` manifest, RAG context,
structured planner output, server-owned workflow state, and native tool loop
results when present. ContextAssembler selects only the phase-appropriate
memory layers such as current state, session summaries, peer cards, assistant
commitments, relevant conclusions, contradictions, negative findings, stale
memory markers, and recent transcript within the token budget. Durable
`chat_turn_workflow_steps` store only safe structured step metadata, never
another raw copy of the shopper question. LangChain-compatible provider work
remains internal to `AgenticAssistantPlatformVe.LLM`; controllers, `Chat`, future jobs, and
future RAG modules must not depend on provider SDK structs.

Conversation continuity is application-owned. Phase 48 moves continuity out of
planner patches and old standalone compaction into explicit AgentMemory layers.
Planner attempts receive the assembled current-state context and may emit
non-persistent annotations such as intent, follow-up references, and evidence
gaps. They do not write memory fields. Follow-up turns, topic changes, stale
memory, negative findings, and long-session summaries are handled through
AgentMemory events, reasoning attempts, validation, and accepted Postgres
memory products.

Phase 48 replaces planner-owned memory mutation and standalone context
compaction with an Elixir-native `AgentMemory` boundary inspired by Honcho's
store, reason, query, and inject loop. Honcho remains an architecture reference
only; the platform does not add a Honcho runtime dependency, external memory service,
or provider abstraction. Accepted memory is stored only in the platform Postgres
database under tenant-scoped contexts.

`AgentMemory` owns memory products derived from completed safe turns, not the
planner. The implemented module responsibilities are:

- `EventBuilder` and `workers/IngestTurnWorker`: convert completed redacted
  turns, safe tool outcomes, public product-card metadata, and negative findings
  into idempotent memory events.
- `Deriver` and semantic validation in `Acceptance`: run narrow specialist LLM
  attempts for memory derivation and candidate validation through the shared
  `LLM.AttemptRuntime`.
- `Summarizer` and `Dreamer`: remain local deterministic reasoning attempts for
  now. If they become LLM-backed later, they should use the same attempt
  runtime and safe reasoning-attempt audit boundary.
- `Acceptance`: enforces source provenance, tenant/session ownership, retention
  metadata, privacy class, confidence, and validation status before memory can
  become active.
- `Store`, `ReasoningAttempts`, and the AgentMemory schemas: persist accepted
  observations, conclusions, commitments, peer cards, summaries, context
  manifests, and safe memory reasoning-attempt metadata.
- `ContextAssembler`, `ContextBudget`, and `ContextLayer`: select summaries,
  peer cards, current state, commitments, relevant conclusions, contradictions,
  negative findings, recent transcript, RAG/live facts, and workflow state within
  the phase token budget.
- `MemoryGuard`: blocks unsupported topic drift and unsafe planner-only visible
  responses before they reach the shopper.
- `workers/PruneMemoryWorker`: removes expired events, rejected candidates,
  context manifests, and short-retention reasoning attempts without deleting
  allowed summaries or usage rollups.

Planner outputs may contain non-persistent annotations such as current intent,
follow-up references, evidence gaps, and tool objectives. They must not directly
write durable facts, peer cards, summaries, commitments, conversation goals, or
unresolved memory fields. Memory changes flow through `AgentMemory` events,
reasoning attempts, validation, and accepted-memory persistence.

Live routing is tenant-configured as an ordered list of explicit provider/model
route ids such as `openrouter/openai/gpt-oss-120b` and
`openrouter/deepseek/deepseek-v4-flash`. OpenRouter is the active production
provider path. The first route is primary. Later routes are app-owned fallbacks
only for typed runtime/provider failures and retryable strict contract failures
such as timeouts, rate limits, capacity limits, `invalid_json`, invalid shape,
or provider unavailability, not for ordinary answer quality concerns.

For paid OpenRouter production routing, the tenant can also configure an ordered
OpenRouter fallback model list. That list is serialized as one OpenRouter
`models` request so OpenRouter can perform model/provider fallback inside a
single platform attempt while `provider.require_parameters=true` keeps strict
structured-output capabilities mandatory. App-owned route fallback remains a
separate layer for typed platform/provider failures. The default OpenRouter provider
policy is capability-first, prefers p90 throughput of at least 50 tokens/second
when OpenRouter has performance metadata, and sorts preferred candidates by
price without using fixed global price caps.

The final assistant answer uses a bounded structured presentation contract:
shopper-visible plain text plus `none`, `related`, or `recommended` card mode
and selected internal citation keys. The platform validates those keys against the
already retrieved RAG candidates, then exposes only the selected ordered public
cards to the widget. Retrieval rank keys remain internal and no extra tool round
is spent merely to arrange UI cards.

LLM attempts store safe observability metadata such as tenant, session, user
message, assistant message, provider, model, status, latency, token estimates,
attempt-time cost snapshots, error type, and sanitized error text. They do not
store raw prompts, raw provider requests, raw provider responses, provider keys,
or raw customer text.
The safe metadata projection may include attempt-plan fields such as workflow
phase, execution mode, selected route/model, retry policy, retry indexes,
fallback reason, strict response-format proof, tool-call proof, and broad
contract-failure labels. Assistant evaluation reports aggregate those fields in
`attempt_runtime_review` and per-case `attempt_runtime_diagnostics`; they never
include raw prompts, raw messages, provider bodies, credentials, tokens, or
hidden reasoning.

Planner and final-answer attempts also persist an exact safe prompt manifest at
request-build time. The manifest stores ordered sanitized context layers,
source-token estimates, summary/transcript ranges, memory snapshots, recall
status, prompt hashes, route metadata, and reasoning level so historical turn
audits reflect what the attempt actually received instead of reconstructing from
mutable current session state.

Strict planner and final-answer attempts may also store sanitized structured
JSON output audits for seven days. These rows contain normalized/redacted JSON,
schema name/hash, output hash, parse status, and contract failure labels. They
do not store raw provider envelopes, raw prompts, credentials, hidden reasoning,
or raw customer text, and they are pruned with the same short-retention posture
used for recent chat evidence.

Widget turn streams still keep a 120 second client/SSE guard, but backend turns
also persist a deadline before that guard. A scheduled watchdog marks stale
queued/running turns failed with `backend_turn_deadline` and broadcasts the
terminal state when possible, so normal clients receive the backend-owned state
instead of waiting for a local stream timeout.

`Usage` owns append-only tenant usage events and daily rollups. Events are
emitted from domain contexts after safe local state changes, such as chat
messages, LLM attempts, RAG retrieval traces, and integration events. Rollups
aggregate counts, token totals, cost estimates, provider/model names, statuses,
and error categories by tenant/day. They do not store raw prompts, raw provider
payloads, raw customer messages, tokens, credentials, or transcripts.

`Usage` also owns global pricing scenarios used by operator economics planning.
Historical attempt rows keep the estimate written at attempt time; editable
calculator scenarios are live what-if projections and must not rewrite old
usage history. Active write-time pricing resolves by `provider + model`, so new
attempt snapshots follow the current configured route price without conflating
different providers.

### LLM Analytics Read Model

`AgenticAssistantPlatformVe.Usage.Analytics` is the bounded read boundary for global admin
analytics and tenant LLM operations. Global reads are owner-only. Tenant reads
require `Tenants.Scope`; a tenant ID from URL query parameters cannot replace
that scope. Filters allow date, tenant for global views only, workflow phase,
model, route, attempt outcome, and deterministic diagnosis category. Every
query window is UTC and capped at 31 inclusive days.

The first-pass and recovery measures are message cohorts keyed by
`tenant_id + user_message_id` inside the selected window:

- First-pass success counts cohorts whose attempt number 1 succeeded. Its
  denominator is all message cohorts with stored attempts.
- Recovered success counts cohorts with a failed/retrying attempt followed by a
  higher-numbered successful attempt. Its denominator is first-pass failures.
- Terminal failure counts cohorts with at least one failed/retrying attempt and
  no successful attempt in the window.
- Ordered-route fallback counts attempts with a positive stored route index or
  the explicit `ordered_route_fallback` retry policy.

Wall time and provider time are deliberately separate. Wall p50/p95 use the
Platform-owned attempt latency. Provider p50/p95 use the safe
`provider_elapsed_ms` metadata only and remain partial when providers did not
report it. Provider actual cost remains separate from the attempt-time estimate;
both are aggregated as integer micros and converted to `Decimal` values at the
read boundary. Missing actual cost is coverage loss, not a fabricated zero-cost
provider call.

Prompt-budget utilization requires a safe attempt context manifest with a
positive hard input cap. Memory participation requires explicit safe memory
snapshot or source-token attribution. Historical rows without those fields are
reported as partial or unavailable rather than inferred. Earliest reliable
dates are:

- attempts: May 8, 2026
- turns: May 15, 2026
- prompt budget: May 18, 2026
- provider timing: May 24, 2026
- provider actual cost: June 1, 2026
- memory attribution: June 3, 2026

Analytics assigns and tables contain only aggregate values, safe dimensions,
safe IDs, and deterministic diagnosis output. They never load message content,
prompt content, provider bodies, credentials, or unrestricted metadata.

Retention workers enforce the bounded recent-message policy and prune older
operational detail rows after rollups/summaries can carry safe operational
history. `Oban.Plugins.Cron` schedules usage rollups, chat retention, usage
event pruning, retrieval trace pruning, and integration event pruning. Audit
events remain outside this phase's pruning behavior.

The current `RAG` boundary retrieves tenant-scoped product chunks after a user
message is stored, records a safe retrieval trace, injects compact product
context into the prompt, and stores browser-safe citation metadata on assistant
messages. If chunks are not indexed yet, retrieval falls back to the legacy
product-document path. `LLM.ToolExecutor` can reuse tenant-scoped RAG search,
product context, and trusted server-side live-facts reads during a bounded tool
round, but Phoenix remains the executor and authorization boundary. Widget
responses may expose citation keys, product titles, product URLs, images, and
safe live-fact fields, but they do not expose database IDs, tenant IDs,
connection setting IDs, prompts, tokens, or provider payloads.

Staging live LLM QA is gated by semantic RAG health. When Bumblebee/Nx/EXLA is
configured as the expected embedding provider, active catalog chunks should not
remain on `local:hash-v1`, pending, or failed before scarce OpenRouter live QA
requests are spent.

## Phase 51 Admin Query Baseline

Admin operations list state is parsed through
`AgenticAssistantPlatformVe.AdminOperations.Filters`. It allowlists filter, sort, evidence,
pagination, cursor, and internal return-path values. Tenant presentation reads
require `Tenants.Scope`; `ConversationExplorer` applies the tenant predicate to
sessions and each aggregate/event subquery before filtering, ordering, or
limiting results. Its row contract contains identifiers, statuses, counts,
latency, token, and cost aggregates only. It excludes messages, prompts,
provider payloads, unrestricted metadata, anonymous references, and errors.

On June 7, 2026, local `EXPLAIN (ANALYZE, BUFFERS)` checks used 14 sessions, 9
turns, 11 attempts, 4 provider-path events, 6 workflow steps, and 25 usage
events. The tenant-scoped conversation aggregate completed in 3.999 ms.
Recent turns completed in 0.164 ms, recent attempts in 0.799 ms,
provider-path events in 1.026 ms, workflow steps in 0.872 ms, usage events in
0.811 ms, and bounded session export candidates in 0.135-0.190 ms.

Existing tenant-leading indexes served sessions, attempts, provider-path
events, workflow steps, and usage events. PostgreSQL chose sequential scans for
the 9-row turns table in the recent and export checks; that is cheaper at the
measured cardinality and did not justify another index for the Sprint 3
conversation baseline.

Sprint 12 introduced repeated 31-day tenant/date analytics scans over attempts
and turns. Those predicates were not covered by one tenant-leading range index,
so Phase 51 adds named `(tenant_id, inserted_at)` indexes for `llm_attempts` and
`chat_turns`. Global scans continue to use the existing `inserted_at` indexes.
The migration is additive and reversible; no data rewrite or backfill is
required.

### Sanitized Admin Export Boundary

`AgenticAssistantPlatformVe.AdminOperations.SanitizedExport` is the only Phase 51 diagnostic
download builder. It accepts a trusted `Tenants.Scope` and emits versioned JSON
for one scoped session, turn, or attempt, plus CSV for the current tenant
analytics window. It projects explicit operational fields rather than
serializing schemas, LiveView assigns, persistence metadata, or provider maps.
Session and turn exports omit message text even when a redacted copy exists in
the short-retention browser workspace.

The builder recursively validates the projected document before encoding. It
rejects prohibited keys and secret-shaped values, caps nesting at eight levels,
caps aggregate list rows at 100, caps analytics dates at 31 inclusive UTC days,
and caps output at 256 KiB. CSV cells beginning with formula operators are
prefixed before standard quoting. A rejected document produces no partial
download.

Export controller routes are read-only owner-authenticated GETs under the
tenant admin namespace. Successful responses use attachment filenames built
from safe public IDs and UTC dates, disable caching and MIME sniffing, and write
a content-free `admin.export` audit event before sending bytes. Audit metadata
contains only export kind, tenant scope label, canonical filter hash, row count,
and result. Export content is never persisted, logged, flashed, or copied into
audit metadata.

Attempt comparison uses a separate allowlisted projection for route, provider,
model, outcome, wall/provider time, token count, cost, and deterministic
diagnosis category. URL selection is limited to three tenant-owned sibling
attempts. Nested investigation return targets are parsed as bounded internal
admin paths and allowlisted by tenant and destination family; external,
protocol-relative, malformed, and cross-tenant targets fall back to the
canonical scoped workspace.

Re-run the same plans against production-like cardinality before adding
`(tenant_id, last_seen_at, id)` or `(tenant_id, inserted_at, id)` ordering
indexes. Add one only when the measured plan shows material tenant-row
filtering, sorting, or latency beyond the bounded admin target. A production
index migration must review write amplification and disk space, use concurrent
PostgreSQL index creation/removal when lock duration would affect live traffic,
and provide a reversible `down/0` that drops only the named Phase 51 index.

## Tenant Scope Convention

`AgenticAssistantPlatformVe.Tenants.Scope` is the trusted in-app tenant identity object for future private contexts. APIs, controllers, LiveViews, jobs, and provider callbacks should resolve incoming identity to a scope first, then pass that scope into context functions instead of passing raw tenant IDs from params.

Browser widget access combines `tenant_public_id`, a browser-safe widget token, and an allowed `tenant_origins` entry. Server-to-server integrations will use integration/admin tokens resolved by digest and should not rely on browser origin allowlists for authentication.

`AgenticAssistantPlatformVe.Widget` owns tenant widget settings such as enabled state, position, color, welcome copy, prompts, locale, tone, and optional HTTPS avatar URL. Public widget config excludes database IDs, token metadata, digests, integration settings, and admin-only metadata.

## Token Boundary

`AgenticAssistantPlatformVe.ApiKeys` owns widget, integration, and admin token lifecycle. Raw tokens use type-specific prefixes for operator ergonomics, but only HMAC-SHA256 digests are stored. Creation and rotation return the raw token once; verification resolves a raw token into an active tenant scope only after checking digest, type, scopes, status, expiration, and widget origin requirements.

`AgenticAssistantPlatformVe.Accounts` owns internal platform operator authentication for `/admin`.
Operator accounts are not tenant accounts. Authentication uses email/password
login, hashed passwords through `bcrypt_elixir`, hashed browser session tokens,
and a server-enforced global `owner` role.

`AgenticAssistantPlatformVe.Audit` stores sanitized operator events for login/logout and sensitive admin mutations. Audit metadata is compact and redacts or drops token, password, prompt, transcript, provider payload, and credential-like keys.
