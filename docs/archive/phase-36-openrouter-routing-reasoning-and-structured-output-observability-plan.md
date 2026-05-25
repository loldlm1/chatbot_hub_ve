# Phase 36: OpenRouter Routing, Reasoning, And Structured Output Observability

**Generated**: 2026-05-23
**Estimated Complexity**: High
**Status**: Sprint 7 deployed to staging; OpenRouter and Cerebras widget-path QA passed

## Overview

Phase 35 proved the current paid OpenRouter `openai/gpt-oss-120b` route can
complete the same production-like two-turn widget workflow as direct Cerebras:
a simple planner-only greeting followed by a catalog turn with planner, server
tool evidence, and final-answer structured output.

Phase 36 turns that proof into a production-grade routing and observability
layer. The main changes are:

- Replace the hardcoded OpenRouter GPT-OSS planner-low special case with
  tenant-configurable, admission-tested per-phase reasoning controls.
- Make OpenRouter model and provider fallback semantics explicit, auditable,
  and cost/performance-aware.
- Clarify widget turn deadlines so backend state fails fast when providers
  fail, while the 120 second stream guard remains only a client/SSE protection.
- Store and display safe structured JSON outputs for planner/final-answer
  attempts without persisting raw provider responses, raw prompts, credentials,
  or raw customer text.
- Rank OpenRouter provider choices by required hard capability support first,
  then throughput floor, then cost, instead of hardcoding an expensive provider
  order.
- Keep the production tenant routing path OpenRouter-only while preserving
  direct Cerebras as a parity QA route, not as the default production fallback.

This phase should not change prompts, e-commerce read-only boundaries, widget
public contracts, or RAG behavior except where metadata is needed to audit the
same behavior more clearly.

## Execution Notes

- 2026-05-24 local implementation added tenant reasoning controls, OpenRouter
  fallback model configuration, provider policy strategy handling, selected
  OpenRouter provider metadata capture, sanitized seven-day structured-output
  audit storage, and backend widget turn deadlines.
- 2026-05-24 staging QA found that OpenRouter can accept the primary
  `openai/gpt-oss-120b` route while internally returning
  `openai/gpt-oss-20b` from the `models` fallback list. That fallback returned
  valid JSON for a different contract shape. The runtime now keeps the failed
  fallback-model attempt and structured-output audit, then retries once with
  the primary route model pinned through
  `retry_policy=openrouter_primary_model_contract_retry`.
- 2026-05-24 follow-up staging QA proved the primary retry path worked, then
  exposed a separate planner-normalization issue: models can fill required
  `price_filter` fields with punctuation placeholders even when no price
  comparison is requested. Planner normalization now ignores malformed
  price-filter noise when price filtering is not required, while still failing
  malformed required price filters and preserving ambiguous-currency
  clarification behavior for real price comparisons.
- 2026-05-24 final OpenRouter staging QA then exposed a provider response-shape
  issue: OpenRouter returned HTTP 200, `finish_reason=stop`, and token usage,
  but no assistant message content for a strict planner request. The app already
  recorded this as `contract_failure=missing_message_content` with safe shape
  diagnostics. The current patch aligns OpenRouter reasoning requests with the
  documented default by sending `reasoning.exclude=false` unless explicitly
  overridden, and normalizes audit metadata so `reasoning_exclude=false` remains
  visible instead of being collapsed to missing.
- 2026-05-24 the local quality size gate was aligned with the updated agentic
  code-quality reference: `>2100` lines is blocking, `>1300` requires review,
  while `800` and `300` remain maintainability guidance for future extraction
  work.
- 2026-05-24 staging QA after the visible-reasoning patch proved the request
  metadata was accurate but still found one OpenRouter provider endpoint
  returning `finish_reason=stop` with reasoning shape data and no structured
  `message.content` for a strict planner turn. The route policy now uses
  OpenRouter's model-partitioned price sorting so providers for the primary
  model are exhausted before model fallback, and adds configurable per-model
  provider ignores with `openai/gpt-oss-120b` temporarily excluding
  `deepinfra` until that endpoint is re-admitted by a live strict-output probe.
- 2026-05-24 staging QA after the provider-admission patch exposed two
  remaining runtime edges before the phase could close. A valid but awkward
  planner greeting response used `completion_mode=answer_now` with the visible
  text in `clarification_question` instead of `simple_answer_text`; planner
  normalization now accepts that as the user-visible planner-only answer. A
  later OpenRouter request also outlived the backend turn watchdog, leaving the
  LLM attempt in `started`; provider calls are now wrapped by an app-side
  timeout guard so the attempt fails with `timeout_layer=provider_call_guard`
  before the 110 second turn deadline.
- 2026-05-24 follow-up planning clarified that OpenRouter reasoning must be
  treated as a tenant/provider execution contract, not as a best-effort hint.
  Automatic retries that disable reasoning after `missing_message_content`
  should be replaced by app-owned route/provider fallback that preserves the
  requested reasoning policy unless an operator explicitly enables a
  compatibility-degradation mode. The same follow-up also needs app-owned
  OpenRouter route candidates so the primary model can use one provider policy
  while fallback models use a different policy.
- Local verification passed:
  - focused Phase 36 suites: `124` tests, `0` failures.
  - affected structured-output/deadline suite after final audit patch: `9`
    tests, `0` failures.
  - OpenRouter request/route focused suite after internal-strategy scrub: `16`
    tests, `0` failures.
  - fallback-model contract retry focused suite: `5` tests, `0` failures.
  - `mix quality.agent`: passed all six baseline checks.
  - `mix quality.agent` after the visible-reasoning patch: passed all six
    baseline checks.
  - planner price-filter normalization focused suite: `23` tests, `0`
    failures.
  - `mix precommit`: `499` tests, `0` failures.
- 2026-05-24 Sprint 7 deployed to staging through commit `07e2c34`
  (`Normalize planner-only contradictions`). The final live widget-path QA used
  one simple greeting turn and one concrete catalog recommendation turn for
  both direct Cerebras and OpenRouter. Cerebras session
  `chat_sess_7nRKZaIYZ3yPtrt40BRHdF6Y` completed with planner-only attempt
  `716`, then planner/final-answer attempts `717` and `718`. OpenRouter session
  `chat_sess_u_pkD6N_sJyFGsVx2oLU_AHV` completed with planner-only attempt
  `719`, then planner/final-answer attempts `720` and `721`. All final QA
  attempts succeeded, OpenRouter kept planner reasoning at `medium`, and the
  OpenRouter final-answer attempt used `high` within the configured
  final-answer effort range.
- Sprint 7 runtime work is complete for staging handoff. Manual admin/widget QA
  can focus on operator-facing audit clarity and tenant settings ergonomics.

## Current Findings

- OpenRouter reached the production-like paid `openai/gpt-oss-120b` route and
  correctly recorded strict-output request metadata, selected provider metadata,
  token usage, and safe response-shape diagnostics. Sprint 7 staging QA passed
  the same widget-path greeting and catalog-answer workflow as Cerebras while
  preserving OpenRouter reasoning.
- OpenRouter is equivalent to Cerebras for the current staged widget workflow,
  but it remains operationally different:
  - Direct Cerebras is one known provider.
  - OpenRouter is a gateway that may route the same model through several
    backend providers; each backend can differ in strict-output enforcement,
    latency, pricing, and reasoning behavior.
- The current paid OpenRouter GPT-OSS 120B route now supports tenant-selected
  planner effort and targets planner `medium` by default. Reasoning stays
  enabled; the compatibility fix is to keep reasoning output visible to
  OpenRouter responses (`exclude=false`) while only storing safe shape metadata,
  not raw reasoning text.
- OpenRouter supports provider fallback for a model and model fallback through
  the `models` array. Paid routes should keep `sort.partition=model` so
  providers for the first model are tried before lower-priority model fallbacks.
  Provider endpoints that fail the strict structured-output contract can be
  temporarily denied with app config (`provider_ignores`) until a live probe
  re-admits them.
- OpenRouter provider policy is request-level. That is sufficient when all
  fallback models share one policy, but it cannot express a production desire
  such as `openai/gpt-5.4-nano` with `capability_only`, then other fallback
  models with `capability_throughput_price`. The runtime now uses app-owned
  route candidates so each candidate owns its model list, provider policy,
  retry budget, and audit metadata.
- Disabling reasoning after an OpenRouter strict-output missing-content
  response is not the default fallback. The runtime keeps reasoning enabled,
  attributes the failure to the selected provider/model path when metadata
  supports it, and moves to another admitted route candidate within the tenant
  retry budget. Reasoning degradation remains opt-in and auditable.
- The widget turn stream waits up to 120 seconds only for a terminal PubSub
  event. Normal provider failures do not wait 120 seconds: provider adapters
  return timeout/rate-limit/provider errors earlier and the backend broadcasts
  the terminal turn event. Phase 36 now has two backend safeguards for rare
  stuck/no-terminal-event turns: a provider-call timeout guard inside the active
  runtime and a persisted turn watchdog that fails queued/running turns before
  the public stream guard.
- `blank_structured_answer` is not a provider error string. It is the app's
  retry-policy label for a hub validation failure where a strict final-answer
  envelope exists but `answer_text` is empty after trimming
  (`contract_failure=blank_answer_text`).
- The app intentionally does not store raw provider responses today. It stores
  safe metadata, schema proof, prompt manifests, token/latency/cost fields, and
  redacted excerpts for failures. Phase 36 should add sanitized structured
  output storage, not unrestricted raw provider response storage.
- Sanitized structured output storage should follow transcript retention:
  retain for 7 days, then remove completely to avoid unnecessary DB growth.

## External Documentation Notes

- OpenRouter structured outputs require `response_format.type=json_schema` and
  `json_schema.strict=true`; OpenRouter recommends `provider.require_parameters`
  for ensuring the chosen provider supports required parameters:
  `https://openrouter.ai/docs/guides/features/structured-outputs`.
- OpenRouter reasoning output is controlled by the unified `reasoning` object;
  its documented default for `exclude` is `false`, and setting `exclude=true`
  asks OpenRouter to keep reasoning internal while not returning reasoning
  tokens:
  `https://openrouter.ai/docs/use-cases/reasoning-tokens`.
- OpenRouter provider routing supports `sort`, `order`,
  `preferred_min_throughput`, `max_price`, and `require_parameters`:
  `https://openrouter.ai/docs/guides/routing/provider-selection`.
- OpenRouter `preferred_min_throughput` is a preference, not a hard execution
  blocker. Hard blocking is appropriate for required capabilities and max price,
  while throughput should be verified by route admission/probes and refreshed
  provider metadata.
- OpenRouter provider routing supports request-level `ignore` provider slugs.
  Base slugs such as `deepinfra` match all variants for that provider, which is
  useful for temporarily removing a backend endpoint that accepts strict
  parameters but returns an invalid strict response shape.
- OpenRouter model fallback uses the `models` array in priority order:
  `https://openrouter.ai/docs/guides/routing/model-fallbacks`.
- OpenRouter provider policy is sent in the request body and includes
  request-level fields such as `order`, `only`, `ignore`, `allow_fallbacks`,
  `require_parameters`, `data_collection`, `sort`, and throughput/latency
  preferences. Throughput preferences deprioritize lower-performing endpoints;
  they are not a hard execution blocker.

## Prerequisites

- Keep Phase 35 quality gates green before implementation:
  - `mix quality.agent`
  - `mix precommit`
- Use staging as the source of truth for live LLM behavior.
- Preserve tenant/widget settings compatibility. Any new settings need a data
  migration or safe default path.
- Do not expose integration/admin/widget/provider tokens or raw prompts/raw
  customer messages in admin, logs, telemetry, or audit tables.
- Use official OpenRouter documentation before changing request shape, routing
  fields, or metadata assumptions.
- Keep OpenRouter `data_collection: "deny"` as the default production hard
  rule, but make it easy to change from app/runtime configuration if provider
  availability becomes too limited.

## Sprint 1: Archive Phase 35 And Lock Current Runtime Semantics

**Goal**: Capture Phase 35 as completed and make the current OpenRouter/Cerebras
runtime semantics explicit before changing them.

**Demo/Validation**:

- Roadmap shows Phase 35 archived and Phase 36 active.
- Phase 36 plan documents the current behavior and what will intentionally
  change.
- No runtime code changes are made in this sprint.

### Task 1.1: Archive Phase 35 Plan

- **Location**:
  - `docs/archive/phase-35-quality-full-baseline-hardening-and-local-agentic-ratchet-plan.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Move Phase 35 into `docs/archive/`, mark it complete in the
  roadmap, and link the archived plan.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - No active Phase 35 plan remains under `docs/`.
  - Roadmap Phase Status marks Phase 35 complete.
  - The archived plan keeps the Phase 35 staging checkpoint.
- **Validation**:
  - Documentation diff review.

### Task 1.2: Record OpenRouter Findings

- **Location**:
  - `docs/phase-36-openrouter-routing-reasoning-and-structured-output-observability-plan.md`
  - `docs/llm-provider-evaluation.md` if a durable findings update is useful
- **Description**: Record the current answers to the OpenRouter behavior
  questions: strict-output parity, planner-low reason, model/provider fallback
  semantics, widget timeout behavior, and safe structured-output observability.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - The findings distinguish current behavior from desired Phase 36 behavior.
  - The plan names which items are already green and which are still product or
    architecture follow-ups.
- **Validation**:
  - Documentation review.

## Sprint 2: Tenant Per-Phase Reasoning Policy

**Goal**: Replace the hardcoded OpenRouter planner-low exception with explicit
tenant-configurable per-phase reasoning controls that remain safe for strict
structured outputs.

**Demo/Validation**:

- Admin tenant settings show advanced per-phase reasoning controls.
- A tenant can select allowed planner and final-answer policy values without
  editing raw provider options.
- Planner/final-answer attempts record the selected policy and effective
  effort per phase.

### Task 2.1: Design Per-Phase Reasoning Contract

- **Location**:
  - `lib/chatbot_hub_ve/llm/reasoning_policy.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `docs/llm-provider-evaluation.md`
- **Description**: Define supported per-phase reasoning settings:
  - Planner effort: `low`, `medium`, `high`.
  - Final-answer effort policy: planner/runtime recommended effort, clamped by
    tenant-selected minimum and maximum efforts.
  - Target production default: planner `medium`, final-answer minimum `medium`,
    final-answer maximum `high`, once OpenRouter strict-schema probes prove the
    selected model/provider path is stable.
  - Temporary compatibility default may remain planner `low` only until the
    OpenRouter planner-medium root cause is fixed or explicitly documented as
    blocked.
  - Optional future `xhigh` only after model/provider documentation and live
    probes prove the selected route accepts it.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Controls are stored as a stable contract, not provider-specific workaround
    wording.
  - Unsupported effort values fail validation before provider calls.
  - The plan for promoting planner `medium` to default is explicit and backed by
    probe criteria.
  - Final-answer effort still respects planner/runtime assessment of answer
    complexity, bounded by tenant-selected minimum/maximum.
- **Validation**:
  - Unit tests for policy normalization, clamping, and invalid values.

### Task 2.2: Persist Tenant Reasoning Settings

- **Location**:
  - `priv/repo/migrations/*_add_widget_reasoning_policy.exs`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Add widget settings such as
  `planner_reasoning_effort`, `final_answer_reasoning_min_effort`, and
  `final_answer_reasoning_max_effort`, or a compact JSON/map field if that is
  cleaner for migration compatibility.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Existing tenants migrate without behavior change.
  - Settings changeset validates allowed efforts and min/max ordering.
  - The field is tenant-scoped and not browser-secret.
- **Validation**:
  - Migration review.
  - `mix test test/chatbot_hub_ve/widget_test.exs`.

### Task 2.3: Apply Per-Phase Reasoning To Route Attributes

- **Location**:
  - `lib/chatbot_hub_ve/chat/workflow.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/llm/route_catalog_test.exs`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Pass tenant reasoning policy through workflow attrs and
  convert it to phase-specific provider request reasoning. Planner requests use
  the tenant planner effort. Final-answer requests use the planner/runtime
  recommended effort clamped to the tenant final-answer min/max range.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Planner `medium` is the target default once admitted.
  - Planner `low`, `medium`, and `high` are all serializable and auditable.
  - Final-answer effort records both the planner/runtime recommendation and the
    tenant-clamped effective value.
  - Provider requests never send unsupported reasoning effort values.
- **Validation**:
  - Focused route/request-builder tests.
  - Structured-output probe matrix for `low`, `medium`, and `high` before
    marking efforts as production-green for a model/provider path.

### Task 2.4: Add Admin Per-Phase Reasoning UI

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Add advanced tenant controls for planner effort and
  final-answer effort bounds. Show selected settings and the effective per-phase
  effort in the runtime summary and attempt audit.
- **Dependencies**: Task 2.3.
- **Acceptance Criteria**:
  - Admin can change the policy without editing raw JSON or provider internals.
  - The UI explains tradeoffs through concise labels only.
  - No provider keys, prompts, or raw messages are rendered.
- **Validation**:
  - LiveView tests.
  - Targeted admin browser smoke if UI layout changes are meaningful.

## Sprint 3: OpenRouter Model And Provider Routing Policy

**Goal**: Make OpenRouter routing intentionally use provider fallback and model
fallback while preserving strict structured-output guarantees.

**Demo/Validation**:

- A tenant can configure an ordered OpenRouter fallback model list with valid
  models, without typing raw route ids.
- The request sends OpenRouter `models` in priority order and provider
  preferences that require structured-output compatibility.
- Audit shows the effective model/provider selected by OpenRouter when metadata
  is available.

### Task 3.1: Introduce OpenRouter Fallback Model Lists

- **Location**:
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `test/chatbot_hub_ve/llm/route_catalog_test.exs`
- **Description**: Replace raw OpenRouter route editing for production with an
  ordered list of valid OpenRouter model ids. The implementation may represent
  this internally as a route group, but the admin workflow should let operators
  choose and order OpenRouter models directly. A typical production list may be:
  `openai/gpt-5.4-nano`, `openai/gpt-oss-120b`,
  `google/gemma-4-26b-a4b-it`, with only strict-compatible/admitted models
  enabled for production use.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Fallback model lists validate every model against strict runtime
    capabilities and app admission status.
  - Existing single-model route ids continue to work.
  - Production default fallback lists are OpenRouter-only.
- **Validation**:
  - Route catalog tests.
  - Widget settings changeset tests.

### Task 3.2: Serialize OpenRouter Model Fallbacks Correctly

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Ensure selected fallback lists serialize a `models` array in
  priority order. The app should not duplicate a single model into both `model`
  and `models` in a way that hides fallback behavior.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Request body contains all approved model fallbacks in order.
  - Strict schema request body still includes `response_format`.
  - Provider preferences are sent once and apply to the OpenRouter request.
- **Validation**:
  - Request-builder tests for single-model and multi-model fallback paths.

### Task 3.3: Build Capability-First Provider Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/runtime_config.ex`
  - `config/config.exs`
  - `config/runtime.exs`
  - `test/chatbot_hub_ve/llm/route_catalog_test.exs`
- **Description**: Replace the hardcoded `["cerebras", "deepinfra", "groq"]`
  production order with a policy builder that:
  - keeps `require_parameters=true`.
  - keeps `allow_fallbacks=true`.
  - keeps `data_collection="deny"` by default, with a runtime/app-config escape
    hatch if provider availability becomes too limited.
  - ranks only strict-compatible providers.
  - supports per-model routing strategy because future models may not need the
    same throughput/cost ordering policy.
  - default production strategy: hard capabilities first, prefer `p90 >= 50`
    throughput when metadata supports it, then sort cheapest-to-expensive among
    providers that pass the hard gates.
  - alternate strategy: hard capabilities only, for models where throughput or
    price sorting is not the right production selector.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Provider sorting is deterministic and testable.
  - Performance preference does not accidentally block all traffic when
    OpenRouter only treats throughput as a preference.
  - Cost policy does not use fixed global price caps that would block future
    stronger models, but can still rank by live/model pricing.
- **Validation**:
  - Unit tests for policy construction.
  - Request-builder tests proving `require_parameters` and fallback flags.

### Task 3.4: Add Provider Metadata Config/Audit

- **Location**:
  - `lib/chatbot_hub_ve/operations/model_audit.ex`
  - `lib/mix/tasks/llm.model_audit.ex`
  - optional new `lib/chatbot_hub_ve/llm/open_router_provider_catalog.ex`
  - tests under `test/chatbot_hub_ve/operations/`
- **Description**: Add an app-config-first provider metadata policy that can
  explain which providers are admitted, preferred, or rejected for each
  OpenRouter model. This may include a manual probe command later, but Phase 36
  should not require automatic background refresh. Metadata should cover response
  format, structured outputs, tool parameters, pricing, latency, throughput, and
  data-collection policy. Do not persist provider keys or raw prompt/response
  bodies.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Operators can see why a provider is admitted, preferred, or rejected.
  - Metadata includes source (`app_config`, `manual_probe`, or provider docs)
    and last checked timestamp when applicable.
  - Unknown or stale metadata does not silently promote a provider.
- **Validation**:
  - Tests with fixture metadata.
  - `mix llm.model_audit --model openai/gpt-oss-120b` dry run.

### Task 3.5: Prove Fallback Behavior With Tests

- **Location**:
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
  - `test/chatbot_hub_ve_web/controllers/api/v1/widget_controller_test.exs`
- **Description**: Cover the difference between OpenRouter internal fallback
  and app-owned route fallback:
  - OpenRouter internal: one Hub attempt sends multiple `models` and provider
    policy.
  - App-owned: multiple route ids produce separate Hub attempts only for typed
    provider/runtime failures.
- **Dependencies**: Task 3.4.
- **Acceptance Criteria**:
  - Tests prove fallback is not triggered for answer-quality disagreement.
  - Tests prove timeout/rate-limit/provider-unavailable can use fallback.
  - Audit metadata remains clear.
- **Validation**:
  - Focused ExUnit tests.

## Sprint 4: Widget Turn Deadlines And Attempt State

**Goal**: Make backend turn state and UX stream timeout behavior explicit,
observable, and resilient to stuck worker/provider cases.

**Demo/Validation**:

- A normal provider error fails and broadcasts before the 120 second stream
  guard.
- A stuck turn is marked failed by a backend deadline/watchdog, not only by the
  SSE client timing out.
- Admin audit distinguishes provider timeout, app stream timeout, and watchdog
  deadline.

### Task 4.1: Document Current Timeout Layers

- **Location**:
  - `docs/architecture.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Document current timeout behavior:
  - OpenRouter complete timeout defaults to 15 seconds.
  - OpenRouter stream timeout defaults to 45 seconds.
  - Cerebras complete/stream timeout defaults to 90 seconds.
  - Widget turn stream waits up to 120 seconds for PubSub terminal events.
- Backend turn deadline should fire before the public widget stream guard so the
  client receives an authoritative backend terminal state instead of inventing a
  local timeout state.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Docs clarify that the 120 second wait is not active polling.
  - Docs clarify provider failures are broadcast as soon as backend receives
    them.
- **Validation**:
  - Documentation review.

### Task 4.2: Add Turn Deadline Metadata

- **Location**:
  - `lib/chatbot_hub_ve/chat/turn.ex`
  - `lib/chatbot_hub_ve/chat/turn_store.ex`
  - `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - `priv/repo/migrations/*_add_chat_turn_deadline.exs`
- **Description**: Persist a server-side deadline such as `deadline_at` or
  `expires_running_at` when a turn starts running.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Deadline defaults finish before the 120 second widget stream guard, with
    enough budget for planner/tool/final-answer workflow under normal provider
    timeout settings.
  - Existing turns migrate safely.
  - Deadline metadata is tenant-scoped.
- **Validation**:
  - Migration review.
  - Turn lifecycle tests.

### Task 4.3: Add Stale Running Turn Watchdog

- **Location**:
  - `lib/chatbot_hub_ve/chat/workers/turn_deadline_worker.ex`
  - `config/config.exs`
  - `test/chatbot_hub_ve/chat_turn_test.exs`
- **Description**: Add an Oban-backed watchdog or scheduled worker that marks
  stale running turns failed with a distinct timeout type and broadcasts a
  terminal event when possible.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Stale running turns do not remain indefinitely in `thinking`.
  - Failure metadata distinguishes watchdog deadline from provider receive
    timeout.
  - No duplicate assistant message is created if a late provider response
    arrives after the deadline.
- **Validation**:
  - Oban worker tests.
  - Turn lifecycle race-condition tests.

### Task 4.4: Improve Widget/Admin State Labels

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/*`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Ensure public widget errors and admin audit labels clearly
  separate:
  - provider timeout.
  - rate limit/capacity limit.
  - backend watchdog deadline.
  - client/SSE stream timeout.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Widget still exposes safe generic user-facing errors.
  - Admin has the precise diagnostic labels.
  - No raw provider payloads or prompts are shown.
- **Validation**:
  - Controller/LiveView tests.
  - Compact browser smoke for widget retry/error behavior.

## Sprint 5: Safe Structured Output Storage And Admin Audit

**Goal**: Let operators inspect the structured JSON the app actually validated
without storing unrestricted raw provider responses.

**Demo/Validation**:

- Admin can inspect sanitized planner decision JSON and final-answer envelope
  JSON for a successful attempt.
- Failed strict-output attempts show sanitized parse diagnostics and excerpts.
- Sensitive data redaction and tenant scoping are enforced in tests.

### Task 5.1: Define Structured Output Audit Schema

- **Location**:
  - `lib/chatbot_hub_ve/llm/structured_output_audit.ex`
  - `priv/repo/migrations/*_create_llm_structured_output_audits.exs`
  - `docs/security.md`
- **Description**: Create a tenant-scoped table or embedded audit record for
  sanitized structured outputs. Prefer fields such as:
  - `tenant_id`
  - `llm_attempt_id`
  - `workflow_phase`
  - `schema_name`
  - `schema_sha256`
  - `output_sha256`
  - `output_redacted`
  - `output_excerpt_redacted`
  - `parse_status`
  - `contract_failure`
  Add a 7-day pruning path aligned with transcript retention.
- **Dependencies**: Sprint 4 can run in parallel after Sprint 1.
- **Acceptance Criteria**:
  - Raw provider response bodies are not stored by default.
  - Stored output is size-bounded and redacted.
  - Tenant ownership is enforced by DB constraints and context functions.
  - Structured output audit rows are completely removed after 7 days.
- **Validation**:
  - Migration review.
  - Schema/context tests.

### Task 5.2: Capture Planner Structured Outputs

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Persist the sanitized planner decision after contract
  validation. Store only the normalized decision fields, not the raw prompt or
  full provider envelope.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Successful planner-only turns have inspectable planner JSON.
  - Planner contract failures store parse status and safe excerpt when
    available.
  - Existing attempt metadata remains backwards compatible.
- **Validation**:
  - Planner phase tests.

### Task 5.3: Capture Final-Answer Structured Outputs

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Persist the sanitized final-answer envelope after validation
  and card selection. Include selected citation/product keys only as safe
  internal keys already present in evidence.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - `answer_text`, card mode, selected products/citations, and validation
    status are inspectable.
  - `blank_answer_text` and `missing_required_fields` failures are visible with
    safe diagnostics.
  - Output storage does not duplicate full transcripts.
- **Validation**:
  - Final-answer tests.
  - Failure contract tests.

### Task 5.4: Render Structured Output In Admin Audit

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - tests under `test/chatbot_hub_ve_web/live/admin/`
- **Description**: Add collapsible admin sections for sanitized structured
  output JSON near the existing context manifest and attempt diagnostics.
- **Dependencies**: Task 5.3.
- **Acceptance Criteria**:
  - Admin can compare planner/final JSON against attempts and workflow steps.
  - All admin operators who can view chat audit can view sanitized structured
    output for now.
  - The UI does not expose raw provider responses or sensitive values.
  - Large JSON is truncated or collapsible without layout breakage.
- **Validation**:
  - LiveView tests.
  - Targeted admin browser smoke.

## Sprint 6: Provider Routing QA And Staging Handoff

**Goal**: Prove the new routing/reasoning/observability architecture with
focused tests, app-level probes, and real staging widget-path QA.

**Demo/Validation**:

- `mix quality.agent` and `mix precommit` pass.
- OpenRouter fallback model list passes structured-output probes for admitted
  per-phase reasoning settings.
- Real widget-path QA passes on OpenRouter and Cerebras.

### Task 6.1: Add Structured Probe Matrix For Reasoning Profiles

- **Location**:
  - `lib/mix/tasks/assistant.structured_probe.ex`
  - `lib/chatbot_hub_ve/operations/structured_output_probe.ex`
  - tests under `test/chatbot_hub_ve/operations/`
- **Description**: Extend probes to test OpenRouter fallback model lists,
  provider policy, and per-phase reasoning settings without spending live
  attempts unless `--execute` is passed.
- **Dependencies**: Sprints 2 and 3.
- **Acceptance Criteria**:
  - Dry-run prints model list, provider policy, schema proof, and reasoning
    policy.
  - Execute mode records provider-safe diagnostics only.
- **Validation**:
  - Probe task tests.
  - Dry-run command review.

### Task 6.2: Add OpenRouter Fallback QA Harness

- **Location**:
  - `lib/chatbot_hub_ve/operations/live_llm_smoke.ex`
  - optional new `lib/chatbot_hub_ve/operations/provider_fallback_smoke.ex`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a bounded staging smoke that can prove OpenRouter model
  fallback/request metadata without exposing provider keys or raw responses.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Smoke is explicit and capped.
  - It prints safe selected model/provider metadata when returned.
  - It stops on auth/quota/provider-policy failures.
- **Validation**:
  - Dry-run smoke.
  - One live run only when quota/credits are available.

### Task 6.3: Run Local Quality Gates

- **Location**:
  - whole repo
- **Description**: Run the standard local gates after implementation.
- **Dependencies**: All prior implementation tasks.
- **Acceptance Criteria**:
  - `mix quality.agent` passes.
  - `mix precommit` passes.
  - Focused tests from changed files pass before broad gates.
- **Validation**:
  - Command output summary in execution notes.

### Task 6.4: Deploy And Run Two-Provider Widget QA

- **Location**:
  - staging
  - `docs/deployment/staging-runbook.md`
  - Phase 36 execution notes
- **Description**: Deploy staging and run the two-turn real widget-path QA:
  - OpenRouter fallback model list session: `Hola`, then catalog request.
  - Cerebras parity session: `Hola`, then catalog request, only to confirm
    shared structured-output runtime behavior remains healthy.
- **Dependencies**: Task 6.3.
- **Acceptance Criteria**:
  - Greeting completes planner-only with skipped final-answer step.
  - Catalog turn completes planner/tool/final-answer.
  - OpenRouter attempts record selected model/provider metadata when available.
  - Production tenant route remains OpenRouter-only after QA.
  - Structured output audit rows exist for planner and final-answer attempts.
  - No unresolved contract failures or stuck-running turns occur.
  - If OpenRouter selects a non-primary model that violates the hub structured
    contract, the failed fallback-model attempt is visible in audit and the
    retry pins the primary route model before the user-visible turn completes.
- **Validation**:
  - Staging `/up`.
  - Compact browser/widget smoke.
  - Safe QA report with session IDs, attempt IDs, statuses, routes, token
    counts, and failure labels only.

## Sprint 7: Reasoning-Preserving OpenRouter Route Candidates And Retry Policy

**Goal**: Replace reasoning-degrading compatibility retries with tenant-owned,
reasoning-preserving retry/fallback semantics, and support per-candidate
OpenRouter provider policies so one primary model can use `capability_only`
while fallback candidates use throughput/price-aware routing.

**Demo/Validation**:

- A tenant can configure automatic known-response-error retry budget as an
  integer. `0` means no backend automatic retry; the widget retry button starts
  the next user-visible attempt. `1` remains the production default for one
  bounded backend retry where policy permits it.
- OpenRouter `missing_message_content` with reasoning enabled does not silently
  retry with reasoning disabled by default.
- A route candidate can use a single model with `capability_only`, then fall
  through to another OpenRouter candidate with ordered fallback models and
  `capability_throughput_price`.
- Admin audit distinguishes provider/model contract failure, app-owned retry,
  route-candidate fallback, and any explicitly enabled reasoning-degradation
  compatibility mode.

### Task 7.1: Define App-Owned OpenRouter Route Candidate Contract

- **Location**:
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `test/chatbot_hub_ve/llm/route_catalog_test.exs`
- **Description**: Introduce an internal route-candidate shape that can express
  per-candidate OpenRouter settings instead of applying one provider policy to
  every fallback model in one request. The target production shape is:
  - candidate 1: `models=["openai/gpt-5.4-nano"]`,
    `provider_strategy="capability_only"`.
  - candidate 2: fallback model list such as
    `["openai/gpt-oss-120b", "openai/gpt-oss-20b",
    "google/gemma-4-26b-a4b-it"]`,
    `provider_strategy="capability_throughput_price"`.
  Keep current single-route settings backward-compatible while making the
  normalized candidate list explicit in audit metadata.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Route normalization produces deterministic app-owned candidates.
  - Each candidate can carry a different provider policy.
  - Existing `openrouter/openai/gpt-oss-120b` settings continue to resolve.
  - Duplicate model ids inside a candidate are removed without removing the
    ability to configure the same model in a separate candidate if policy
    differs.
- **Validation**:
  - Route catalog tests for single candidate, multi-candidate, duplicate model,
    and backward-compatible tenant settings.

### Task 7.2: Add Tenant Automatic Response Retry Budget

- **Location**:
  - `priv/repo/migrations/*_add_llm_response_retry_budget_to_widget_settings.exs`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve/widget_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Add an integer tenant/widget setting for automatic backend
  retries of known LLM response-shape failures. Use a conservative name such as
  `llm_response_retry_budget` or `automatic_llm_response_retries`. Default to
  `1`, allow `0`, and cap the upper bound to avoid runaway provider spend. This
  setting controls app-owned contract retries only; it does not disable
  OpenRouter internal provider fallback inside one request.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Default existing tenants to one bounded automatic retry.
  - `0` produces no backend automatic retry for known response-shape failures;
    the user-visible widget retry button remains the retry mechanism.
  - Retry budget is visible in admin settings and attempt audit.
  - Budgeted retries increment attempt numbers and token/cost audit normally.
- **Validation**:
  - Migration review.
  - Settings changeset tests.
  - LiveView tests.

### Task 7.3: Remove Default Reasoning-Degradation Retry

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/llm/error.ex`
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
- **Description**: Replace the current default retry that turns OpenRouter
  reasoning off after `contract_failure=missing_message_content` with a
  reasoning-preserving recovery path. The default path should:
  - mark the failed attempt as a strict-output provider/model contract failure.
  - keep the requested reasoning policy intact.
  - consume one tenant retry budget unit only when a backend automatic retry is
    allowed.
  - move to the next admitted route/provider candidate instead of retrying the
    same failing provider path when selected provider metadata identifies the
    likely root cause.
  A separate explicit compatibility flag may keep the old
  `reasoning=false` retry available for manual emergency use, but it must be
  off by default and clearly labeled in audit.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - `missing_message_content` no longer disables reasoning by default.
  - Planner and final-answer phases share the same retry-budget semantics.
  - Audit labels show `reasoning_preserved=true` for default retries.
  - Optional compatibility-degradation retries require explicit config and are
    labeled separately.
- **Validation**:
  - Attempt-runner tests for planner and final-answer phases.
  - Tests proving retry budget `0` fails terminally without backend retry.
  - Tests proving retry budget `1` performs exactly one app-owned retry.

### Task 7.4: Attribute Missing Content To Provider/Model Candidate

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider_response_diagnostics.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - tests under `test/chatbot_hub_ve/llm/` and
    `test/chatbot_hub_ve_web/live/admin/`
- **Description**: When OpenRouter returns a strict-output response shape with
  no `message.content`, capture safe selected provider/model metadata and mark
  the provider/model candidate as the likely failed path. Do not store raw
  provider response bodies or hidden reasoning text. If OpenRouter does not
  expose enough selected-provider metadata, record that the root cause is
  unresolved and fall back by route candidate rather than retrying the same
  unknown path.
- **Dependencies**: Task 7.3.
- **Acceptance Criteria**:
  - Admin audit can answer whether the failed response came from OpenRouter,
    which model was returned, and which provider endpoint was reported when
    available.
  - Missing selected-provider metadata is explicit, not guessed.
  - Provider ignores or candidate fallback avoid repeating the same known bad
    provider path within the retry budget.
- **Validation**:
  - Provider diagnostics tests with OpenRouter responses that include and omit
    `provider_responses`.
  - Admin rendering tests.

### Task 7.5: Enforce Hard Capability Admission Before Attempts

- **Location**:
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Keep using OpenRouter `require_parameters=true`, but do not
  rely only on OpenRouter to protect production behavior. Before a provider
  attempt, validate app-owned hard rules:
  - model is allowed/admitted.
  - strict structured outputs are required and serialized.
  - requested reasoning effort is supported or normalized for that model.
  - data collection defaults to `deny`.
  - provider strategy does not include known denied provider endpoints for the
    model.
  Throughput and price remain routing preferences unless a future product
  decision makes them hard admission rules.
- **Dependencies**: Task 7.4.
- **Acceptance Criteria**:
  - Invalid candidate configuration fails before provider spend.
  - Hard rule failures are marked as configuration/admission failures, not
    provider failures.
  - Throughput preference remains configurable and does not block all traffic
    accidentally.
- **Validation**:
  - Request-builder and route-policy tests.
  - Model-catalog capability tests.

### Task 7.6: Prove The New Policy With Focused And Staging QA

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `docs/deployment/staging-runbook.md`
  - Phase 36 execution notes
- **Description**: Add coverage for the final desired behavior and then run
  staging QA:
  - OpenRouter primary candidate with `capability_only`.
  - OpenRouter fallback candidate with `capability_throughput_price`.
  - retry budget `0` and `1`.
  - missing-content with reasoning preserved.
  - optional compatibility-degradation mode disabled by default.
- **Dependencies**: Tasks 7.1 through 7.5.
- **Acceptance Criteria**:
  - Focused runtime/provider tests pass.
  - `mix quality.agent` and `mix precommit` pass.
  - Staging OpenRouter two-turn widget QA passes with reasoning preserved.
  - Cerebras parity two-turn QA still passes.
  - Safe QA report includes session IDs, attempt IDs, candidate ids, route,
    model, provider metadata when present, retry policy, retry budget, token
    usage, and terminal status.
- **Validation**:
  - Focused ExUnit suites.
  - `mix quality.agent`
  - `mix precommit`
  - Staging `/up`
  - Real widget-path QA for OpenRouter and Cerebras.

### Sprint 7 Execution Notes

- 2026-05-24 local implementation completed:
  - added app-owned OpenRouter route candidates with per-candidate provider
    strategy metadata.
  - added tenant/widget `llm_response_retry_budget` with default `1`, upper cap
    `2`, admin controls, DB constraint, and attempt-audit metadata.
  - added fallback provider strategy controls so the primary OpenRouter
    candidate can use `capability_only` while fallback candidates use
    `capability_throughput_price`.
  - preserved reasoning on OpenRouter strict-output
    `missing_message_content` recovery; default recovery now moves to the next
    admitted route candidate within retry budget instead of disabling
    reasoning.
  - kept same-model fallback candidates only when provider policy differs,
    allowing a tenant to retry the same OpenRouter model under a different
    provider policy while still deduping unchanged-policy duplicates.
  - captured sanitized OpenRouter selected provider/model metadata from
    `provider_responses` when available without storing raw provider response
    bodies.
- 2026-05-24 follow-up hardening completed after live QA found OpenRouter can
  emit `completion_mode=answer_now` with `needs_tools=false` while still
  filling stale planner-visible tool entries. Planner normalization now trusts
  the explicit `needs_tools=false` flag and drops those stale tool entries, so a
  simple greeting remains planner-only instead of being escalated to a final
  answer call. The same patch normalizes contradictory
  `answer_now + needs_clarification=true` planner envelopes into explicit
  planner-only clarification decisions.
- Local validation passed:
  - `mix test test/chatbot_hub_ve/llm/route_catalog_test.exs
    test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`:
    `15` tests, `0` failures.
  - `mix test test/chatbot_hub_ve/llm test/chatbot_hub_ve/chat/runtime
    test/chatbot_hub_ve/widget_test.exs
    test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs
    test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`:
    `150` tests, `0` failures.
  - `mix quality.agent`: passed all `6` gates. Existing module-size warnings
    remain below fail threshold:
    `test/chatbot_hub_ve/chat_response_test.exs` and
    `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`.
  - planner contradiction focused suite:
    `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs
    test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`: `24` tests,
    `0` failures.
  - Phase 36 focused runtime/provider suite after the final hardening patch:
    `48` tests, `0` failures.
  - `mix precommit`: `509` tests, `0` failures.
- Staging validation passed:
  - deployed commit: `07e2c34`.
  - `/up`: `{"status":"ok","app":"chatbot_hub_ve"}`.
  - final two-turn live widget-path QA:
    - Cerebras `chat_sess_7nRKZaIYZ3yPtrt40BRHdF6Y`: attempts `716`, `717`,
      `718`, all succeeded.
    - OpenRouter `chat_sess_u_pkD6N_sJyFGsVx2oLU_AHV`: attempts `719`, `720`,
      `721`, all succeeded.

## Testing Strategy

- Unit tests:
  - per-phase reasoning policy normalization, validation, and clamping.
  - OpenRouter fallback model list serialization.
  - app-owned OpenRouter route-candidate normalization.
  - provider policy construction and sorting.
  - tenant automatic response retry budget validation and caps.
  - structured output audit redaction and tenant scoping.
- Context/runtime tests:
  - app-owned route fallback only for typed provider/runtime failures.
  - OpenRouter fallback model list remains one Hub attempt unless app-level
    fallback is triggered.
  - OpenRouter missing-content failures preserve tenant reasoning by default
    and consume retry budget only when configured.
  - optional reasoning-degradation compatibility retry is off by default and
    auditable when enabled.
  - watchdog deadline does not duplicate late provider results.
- Controller/LiveView tests:
  - tenant per-phase reasoning UI.
  - admin structured output audit rendering.
  - public widget error labels remain safe.
- Live/provider validation:
  - structured-output probe matrix for OpenRouter `low`, `medium`, and `high`.
  - staged two-turn widget-path QA for Cerebras and OpenRouter.
- Final gates:
  - `mix quality.agent`
  - `mix precommit`

## Potential Risks & Gotchas

- OpenRouter throughput preferences are not hard filters. If the product needs a
  strict `>50 TPS` guarantee, the app must build an admitted provider order from
  fresh provider metadata and still tolerate OpenRouter routing changes.
- OpenRouter internal provider/model fallback may not expose every failed
  backend provider in the final response. If per-provider failed-attempt audit
  is required, the app must keep app-owned route fallback for those paths.
- OpenRouter provider policy is request-level. Different policies per fallback
  model require app-owned route candidates and separate Hub attempts; trying to
  force this into one OpenRouter request would make audit and retry semantics
  misleading.
- Raising planner reasoning from `low` back to `medium` may reintroduce
  strict-schema shape failures for OpenRouter GPT-OSS 120B. Every exposed
  reasoning setting must be admitted by live probes before it becomes
  production-green. The product target is planner `medium` as default, not a
  permanent planner-low workaround.
- Automatically disabling reasoning after missing content can violate tenant
  execution intent. The default retry path should preserve reasoning and move
  to another admitted provider/model candidate; any reasoning-degradation mode
  must be explicit, temporary, and visible in audit.
- A tenant retry budget greater than one can multiply spend quickly because
  each backend retry that reaches a provider can consume tokens. The initial UI
  should cap the value tightly and make `0` a supported choice.
- Storing structured JSON is safer than storing raw provider responses, but it
  can still contain user-provided text. Redaction and size bounds are mandatory.
- A backend watchdog must handle races with late provider responses so a turn
  cannot end with two terminal states or duplicate assistant messages.
- Cost-first provider ordering can reduce spend but may increase latency or
  strict-output failures if low-cost providers report support inaccurately.
  Admission probes and safe rollback are required.

No blocking product questions are required before starting Sprint 1. The plan
assumes advanced per-phase reasoning controls, OpenRouter-only production
fallback models, app-config-first provider admission metadata, 7-day sanitized
structured-output retention, and a backend turn deadline that fires before the
public widget stream guard.

## Rollback Plan

- Keep existing single-route OpenRouter and Cerebras route ids working.
- Default new tenant reasoning policy to the last admitted production-safe
  OpenRouter setting. The target is planner `medium`; if it is not admitted,
  keep planner `low` as a documented temporary compatibility fallback.
- If OpenRouter fallback model lists fail staging QA, disable multi-model
  fallback and keep the current paid single-model route
  `openrouter/openai/gpt-oss-120b`.
- If structured output audit storage causes risk, keep schema proof metadata and
  prompt manifests while hiding or disabling the new structured-output admin
  panel.
- If watchdog deadlines produce false failures, disable the scheduled watchdog
  and keep provider adapter timeouts plus the existing 120 second stream guard.
- If app-owned OpenRouter route candidates create operational risk, keep the
  current single-candidate OpenRouter route and disable multi-candidate retry
  while preserving the tenant retry budget and explicit audit labels.
- If OpenRouter missing-content recovery regresses, temporarily set affected
  tenants to `llm_response_retry_budget=0` so user-visible retry remains manual
  through the widget retry button while provider admission is corrected.
