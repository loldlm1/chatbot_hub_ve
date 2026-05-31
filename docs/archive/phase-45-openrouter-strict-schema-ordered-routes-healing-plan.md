# Plan: Phase 45 OpenRouter Strict Schema Ordered Routes And Healing

**Generated**: 2026-05-28
**Estimated Complexity**: High
**Status**: Complete

## Completion Notes

- Sprint 1 added a safe strict-schema attempt report command:
  `mix llm.strict_schema_report --chat-session-public-id chat_sess_...`.
- The report resolves tenant scope from the chat session and summarizes attempt
  ids, phase, route metadata, selected OpenRouter provider path, strict request
  flags, plugin flags, finish reason, token counts, latency, failure category,
  and strict-schema-specific failure labels without returning raw prompts,
  customer text, provider bodies, credentials, widget tokens, or hidden
  reasoning.
- Sprint 1 added precise strict-schema failure labels alongside the existing
  broader `failure_category` values: `invalid_json`, `invalid_shape`,
  `missing_message_content`, `structured_output_truncated`, `timeout`,
  `route_admission_failed`, and `provider_http_error`.
- Sprint 2 removed the hidden OpenRouter model fallback runtime from the
  ordered-route path. `RouteCatalog.route_candidate_attrs/2` now emits one
  primary candidate per ordered route, OpenRouter candidates send
  `models: [route_model]`, and no new ordered-route attempt uses
  `route_candidate_role = "model_fallback"`.
- Sprint 2 made strict schema retry budget route-local in `AttemptRunner`.
  Missing content and other retryable strict schema failures first retry the
  current route while budget remains, then move to the next ordered route with
  `response_retry_decision` values of `route_retry`,
  `ordered_route_fallback`, or `terminal_phase_failure`.
- Sprint 3 explicitly requests OpenRouter Response Healing for strict
  non-streaming OpenRouter schema calls with
  `plugins: [%{"id" => "response-healing"}]`. Streaming and tool-only requests
  do not receive the plugin.
- Sprint 3 added safe audit proof fields for plugin usage:
  `plugins_sent`, `plugin_ids`, and `response_healing_requested`, and confirmed
  sanitized request I/O preserves plugin ids without exposing secrets or raw
  prompts.
- Sprint 4 added a phase-scoped attempt runner entrypoint, characterized
  final-answer and tool-orchestrator continuation behavior, linked failed
  phase attempts to the latest safe workflow-state handoff metadata, and lets
  widget manual retry resume the failed final-answer phase from a planner
  snapshot when no native tool round state must be reconstructed.
- Sprint 5 refreshed the paid OpenRouter model and route catalogs from the
  public OpenRouter model metadata, added `deepseek/deepseek-v4-flash` and
  `google/gemini-3.1-flash-lite` as strict-approved ordered routes, raised the
  backend ordered-route cap to 10, and stopped passing legacy
  `openrouter_model_fallbacks` into runtime attrs.
- Sprint 6 split the tenant admin settings into separate Widget experience and
  LLM routing forms, removed the visible OpenRouter fallback-model controls,
  made routing saves use routing-specific copy and audit metadata, preserved
  invalid submitted route text with field errors, and covered ordered-route
  dedupe/persistence in focused LiveView and Widget tests.
- Sprint 7 added route-local observability for ordered routes, including
  ordered route index/count, per-route retry index/budget, route exhaustion,
  fallback or terminal failure reason, and `response_retry_decision` values of
  `route_retry`, `ordered_route_fallback`, and `terminal_phase_failure`.
  Provider-path events now aggregate by workflow phase and route id, preserve
  wall elapsed time separately from provider elapsed time, and derive output TPS
  where safe. The provider evaluation docs now require repeated strict-contract
  evidence, a date-stamped reason, and a rollback path before adding OpenRouter
  provider deny/only filters.
- Sprint 8 added `mix openrouter.strict_schema_probe` for tenant-scoped dry-run
  and paid strict-schema route matrices across ordered routes, planner and
  final-answer phases, and raw/healed strict modes. The 2026-05-30 paid QA
  matrix ran 24 guarded OpenRouter probes against three paid routes with 24/24
  strict-schema passes, 12/12 raw strict success, 12/12 healed strict success,
  and no `missing_message_content`, `finish_reason=length`, or strict schema
  failure labels. The measured recommendation for the next staging route order
  is `openrouter/google/gemini-3.1-flash-lite`,
  `openrouter/deepseek/deepseek-v4-flash`, then
  `openrouter/openai/gpt-oss-120b`; one full widget workflow QA pass should
  still be run before making that a deployed tenant default.
- Sprint 9 removed legacy OpenRouter fallback-model settings from the active
  Widget schema, changesets, runtime attrs, route candidate construction, and
  admin audit writes. A reversible migration drops the two legacy columns after
  runtime/UI no longer read them and recreates them with safe defaults on
  rollback.
- Sprint 10 deployed Sprint 9 to staging, applied the Phase 45 route and
  fallback-settings migrations, persisted the measured staging route order
  `openrouter/google/gemini-3.1-flash-lite`,
  `openrouter/deepseek/deepseek-v4-flash`, then
  `openrouter/openai/gpt-oss-120b`, and validated the route order with a paid
  12-attempt strict-schema matrix on the deployed tenant. The matrix passed
  12/12 attempts, including 6/6 raw strict and 6/6 Response Healing strict
  attempts, with no strict-schema failure labels.
- Sprint 10 browser QA passed the admin LLM routing form across desktop,
  tablet, phone, and short-phone viewports, then staging widget QA completed one
  real storefront `/turns/stream` interaction with no retry or visible error
  controls. The newest widget session audit showed strict planner JSON Schema
  request flags, Response Healing plugin proof, and zero hidden
  `model_fallback` candidates.
- `xiaomi/mimo-v2.5` was checked against OpenRouter's public model metadata on
  2026-05-30. It was not added because the metadata did not advertise the
  `structured_outputs` request parameter required by the current strict route
  admission contract. A follow-up direct OpenRouter curl confirmed the model is
  available and can return schema-shaped JSON when `provider.require_parameters`
  is omitted, but OpenRouter rejects even `response_format`-only JSON Schema
  requests for MiMo when `provider.require_parameters=true`, returning no
  eligible endpoint. It remains outside the strict route catalog.
- Post-completion model audit admitted `minimax/minimax-m2.7` after direct
  OpenRouter curl probes confirmed both app-shaped strict JSON Schema output
  and native tool calls with `provider.require_parameters=true`. The updated
  staging order to validate with real widget turns is
  `openrouter/deepseek/deepseek-v4-flash`,
  `openrouter/minimax/minimax-m2.7`,
  `openrouter/google/gemini-3.1-flash-lite`, then the existing fallback routes.

## Overview

Phase 45 makes the live OpenRouter path easier to reason about and more reliable
for strict JSON Schema phases. The current staging evidence shows that the app
is already sending the important strict-output request shape:
`response_format.type=json_schema`, `json_schema.strict=true`,
`structured_outputs=true`, `provider.require_parameters=true`, and no tools for
strict planner/final schema calls. The failures are concentrated in provider
conformance, missing provider message content, truncation, timeout, and the app's
extra hidden OpenRouter model-fallback candidate.

This phase removes the separate "OpenRouter fallback models" concept from both
runtime and admin UX. The runtime should treat ordered routes as the only
fallback sequence:

```text
route 1 attempt 0
route 1 retry 1..N
route 2 attempt 0
route 2 retry 1..N
route 3 attempt 0
route 3 retry 1..N
...
```

With `llm_response_retry_budget = 1`, each route gets two attempts in the failed
phase. Three ordered routes therefore allow at most six attempts for that phase.
Retries are phase-local and route-local. A successful planner phase is not
replayed because a later tool or final-answer phase fails; only the failed phase
continues through its own route/retry budget. Manual retry remains the operator
or shopper-facing full-turn recovery path after all configured routes fail.

Response Healing becomes part of the production-like strict JSON baseline for
OpenRouter non-streaming schema requests. The app should explicitly pass:

```json
{
  "plugins": [
    { "id": "response-healing" }
  ]
}
```

This is still not a substitute for selecting models and provider paths that
natively honor the schema. The evaluation should measure both raw strict success
and healed strict success, then use healed success as the promotion gate and raw
success as the model-quality risk signal.

## Research Summary

### Staging Session Evidence

Audited staging session: `chat_sess_Cmjil-a3N55_Kg1XiOtE2XoB` for the current
tenant. The plan intentionally records only safe identifiers and failure
categories, not raw customer text, raw prompts, or raw provider bodies.

Observed attempts:

- Attempt 944: planner on `openrouter/openai/gpt-oss-120b`; OpenRouter selected
  Google; failed strict shape with scalar content.
- Attempt 945: retry of same route; succeeded.
- Attempt 946: planner on `openrouter/openai/gpt-oss-120b`; failed invalid JSON
  with `finish_reason=length` after a long output.
- Attempt 947: retry of same route; failed shape because required planner fields
  were missing.
- Attempt 948: manual retry; primary route timed out around the current backend
  guard.
- Attempt 949: hidden `model_fallback` candidate under the primary route sent
  `openai/gpt-oss-20b` and `google/gemma-4-26b-a4b-it`; failed missing message
  content.
- Attempt 950: explicit second ordered route `openrouter/openai/gpt-oss-20b`;
  failed missing message content.

Key conclusion: the backend request shape is already mostly correct for strict
JSON Schema, but the fallback semantics are confusing and some selected provider
paths do not reliably satisfy the strict contract. The hidden fallback model
candidate makes route accounting and admin expectations harder to audit.

### Current OpenRouter Documentation Inputs

OpenRouter structured outputs require `response_format` with
`type=json_schema`, a `json_schema` object, and `strict=true` for strict schema
responses. OpenRouter recommends checking supported parameters and setting
`provider.require_parameters=true` so requests are only routed to providers that
support all requested parameters.

OpenRouter provider routing supports `require_parameters`, `data_collection`,
`sort`, throughput and latency preferences, and provider allow/ignore controls.
Latency and throughput preferences are preferences, not hard exclusions. This
phase should not add a latency filter by default; it should first separate wall
time, provider latency, output tokens, finish reason, and tokens per second.

OpenRouter model fallbacks are driven by the request-level `models` array. This
phase intentionally stops using multi-model `models` arrays for ordered-route
runtime fallback. Each ordered route should send exactly one model so the app,
not OpenRouter's model fallback layer, owns route ordering and retry accounting.

OpenRouter plugins can be enabled per request with a `plugins` array. Response
Healing only applies to non-streaming requests using `response_format` with
`json_schema` or `json_object`. It repairs common malformed JSON syntax and
markdown-wrapped JSON, but it does not repair all failures and specifically
cannot fix outputs truncated by `max_tokens`.

Official references:

- OpenRouter structured outputs:
  `https://openrouter.ai/docs/guides/features/structured-outputs`
- OpenRouter provider selection:
  `https://openrouter.ai/docs/guides/routing/provider-selection`
- OpenRouter model fallbacks:
  `https://openrouter.ai/docs/guides/routing/model-fallbacks`
- OpenRouter plugins overview:
  `https://openrouter.ai/docs/guides/features/plugins/overview`
- OpenRouter Response Healing:
  `https://openrouter.ai/docs/guides/features/plugins/response-healing`

## Confirmed Product Decisions

- Keep the public workflow contract as `planned_answer`; use
  "Planner + tool answer" as the admin-facing label where helpful.
- Treat the active runtime as planner plus native tool orchestration plus strict
  final answer.
- The required strict-schema phases are planner and final answer.
- Include Response Healing for OpenRouter non-streaming strict schema requests,
  even if raw strict success is already at or above 90 percent.
- Hard-enable Response Healing for all live OpenRouter strict schema calls. Do
  not make it tenant-configurable in the Phase 45 implementation.
- Do not use free models as a requirement. Paid OpenRouter credits are available.
- Keep provider-prefixed route ids, such as `openrouter/openai/gpt-oss-120b`.
- Let admins configure up to 10 ordered routes. The expected normal operating
  range is 3 to 5 routes.
- Remove the visible "OpenRouter fallback models" setting and remove the runtime
  dependency on it.
- Remove legacy fallback model code, UX, and UI when it improves project
  clarity and does not create unsafe rolling-deploy behavior.
- Keep `provider.require_parameters=true`; do not ignore provider capability
  failures.
- Do not add a hard provider latency rule in this phase. Measure first.
- Split admin settings into two forms: Widget experience and LLM routing.
- Do not restart a whole turn after a later phase failure; resume/retry only the
  failed phase where the runtime can safely do so.

## Prerequisites

- Staging access remains available for read-only audit and paid live probes.
- `OPENROUTER_API_KEY` is configured on staging.
- Existing attempt I/O audit retention is sufficient for the evaluation window.
- No raw provider keys, raw prompts, raw customer messages, widget tokens, or
  credentials are copied into docs, logs, telemetry, or final reports.
- Phase 44 workflow-state snapshot work is compatible with phase-local retry
  accounting. If Phase 44 is not fully deployed before this phase, this phase
  must add only the minimum attempt metadata needed to prove phase-local routing.

## Non-Goals

- Do not add a new public workflow contract.
- Do not add cart, checkout, product mutation, order mutation, or human handoff.
- Do not introduce a new frontend framework or UI dependency.
- Do not permanently store full transcripts or raw provider payloads.
- Do not add static provider deny-lists unless live evidence proves a specific
  endpoint repeatedly violates the strict contract after `require_parameters`.
- Do not solve all answer-quality prompt tuning in this phase. This phase is
  primarily runtime, route, schema, and admin UX reliability.

## Target Runtime Semantics

For every required strict schema phase:

```text
for route in ordered_routes:
  for retry_index in 0..llm_response_retry_budget:
    send one OpenRouter model for this route
    include strict response_format
    include structured_outputs=true
    include provider.require_parameters=true
    include plugins=[{id: "response-healing"}]
    validate the app contract
    if valid: continue workflow from this phase success
  move to next ordered route
fail the phase after all route attempts are exhausted
```

Important details:

- A route retry is not a route fallback. It is the same route and same model
  attempted again after a retryable failure.
- A route fallback starts only after that route has spent its retry budget.
- `missing_message_content`, `invalid_json`, `invalid_shape`,
  `finish_reason=length`, and timeout should all be classified distinctly.
- `finish_reason=length` is a truncation/schema failure, not a provider latency
  failure.
- Tool-only native orchestration requests should not receive Response Healing
  unless they also use a strict `response_format`.
- Streaming requests should not receive Response Healing.

## Candidate Route Matrix

Initial paid ordered route candidates:

1. `openrouter/deepseek/deepseek-v4-flash`
2. `openrouter/openai/gpt-oss-120b`
3. `openrouter/openai/gpt-5.4-nano`
4. `openrouter/google/gemini-3.1-flash-lite`

Evaluation notes:

- `deepseek/deepseek-v4-flash` and `google/gemini-3.1-flash-lite` were added
  to the local model and route catalogs in Sprint 5 after OpenRouter's public
  model metadata confirmed support for `reasoning`, `response_format`,
  `structured_outputs`, `tool_choice`, and `tools`.
- `openai/gpt-5.4-nano` remains in the catalog. OpenRouter's public model
  metadata currently confirms the required strict parameters; a paid staging
  conformance run should still measure actual provider-path behavior before
  promoting the final order.
- Keep `openai/gpt-oss-120b` in the matrix because the current evidence shows
  one retry success and several failure classes; it is useful as a known
  baseline, not necessarily as the first route.

## Sprint 1: Preserve Evidence And Add A Strict Schema Baseline Report

**Status**: Complete.

**Goal**: Convert the staging investigation into repeatable, safe local and
staging audit artifacts before changing runtime behavior.

**Demo/Validation**:

- A safe report can summarize the target staging session by attempt id, route,
  phase, provider path, failure category, strict request flags, plugin flag, and
  retry/fallback labels.
- The report includes no raw customer text, raw prompts, raw provider payloads,
  credentials, or hidden reasoning.

### Task 1.1: Add A Safe Strict Schema Attempt Report Command

- **Location**:
  - `lib/mix/tasks/llm.strict_schema_report.ex`
  - `test/chatbot_hub_ve/operations/strict_schema_report_test.exs`
- **Description**: Add a Mix task or operations module that reads tenant-scoped
  attempt, attempt I/O audit, provider-path, and structured-output audit rows
  and prints a safe JSON or markdown summary for one chat session.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Accepts `--chat-session-public-id`.
  - Requires tenant scoping or resolves tenant from the session.
  - Prints attempt ids, phase, route id, route candidate role, model, selected
    OpenRouter provider, finish reason, latency, token counts, strict request
    flags, plugin request flag, and failure category.
  - Does not print raw messages, prompts, provider bodies, tokens, or secrets.
- **Validation**:
  - `mix test test/chatbot_hub_ve/operations/strict_schema_report_test.exs`
  - Run against staging for `chat_sess_Cmjil-a3N55_Kg1XiOtE2XoB`.

### Task 1.2: Normalize Strict Schema Failure Labels

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider_response_diagnostics.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `test/chatbot_hub_ve/llm/provider_response_diagnostics_test.exs`
- **Description**: Ensure strict schema failures get stable labels useful for
  route decisions.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Labels include `invalid_json`, `invalid_shape`, `missing_message_content`,
    `structured_output_truncated`, `timeout`, `route_admission_failed`, and
    `provider_http_error`.
  - Truncated outputs with `finish_reason=length` are always classified as
    `structured_output_truncated`.
  - Scalar JSON where an object is required is classified separately from syntax
    failure where possible.
- **Validation**:
  - Focused diagnostics tests with sanitized provider-body fixtures.

### Task 1.3: Document The Phase 45 Baseline

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - `docs/archive/phase-45-openrouter-strict-schema-ordered-routes-healing-plan.md`
- **Description**: Record the safe summary of the staging failure pattern and
  the target promotion metrics.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Documents the strict request flags already proven in staging.
  - Documents the hidden model-fallback problem.
  - Documents healed strict success target of at least 90 percent for required
    schema phases.
- **Validation**:
  - Manual doc review.

## Sprint 2: Remove Hidden OpenRouter Model Fallback Runtime

**Status**: Complete.

**Goal**: Make ordered routes the only model fallback system.

**Demo/Validation**:

- For `N` ordered routes and retry budget `R`, a failed strict phase makes at
  most `N * (R + 1)` attempts.
- Each OpenRouter request sends exactly one model in `models`.
- No attempt has `route_candidate_role = "model_fallback"` in the new ordered
  route path.

**Completion Notes**:

- `lib/chatbot_hub_ve/llm/route_catalog.ex` no longer derives OpenRouter
  request `models` arrays or hidden candidates from
  `openrouter_model_fallbacks`.
- `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex` uses one retry policy for
  retryable strict schema failures: current route retry while budget remains,
  ordered-route fallback after route budget exhaustion.
- Missing-content fallback no longer consumes the next route's retry budget or
  records `route_candidate_fallback`; ordered-route attempts keep their own
  `llm_response_retry_remaining` values.
- Focused validation covered two, three, and more than five ordered routes;
  budget 0 one-attempt-per-route behavior; budget 1 two-attempts-per-route
  behavior; and the three-route/six-attempt ceiling.

### Task 2.1: Change RouteCatalog To Produce One Candidate Per Route

- **Location**:
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `test/chatbot_hub_ve/llm/route_catalog_test.exs`
- **Description**: Remove paid-route construction of a second
  `model_fallback` candidate and stop deriving model arrays from
  `openrouter_model_fallbacks`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `route_candidate_attrs/2` returns one candidate per ordered route.
  - Each candidate has `route_candidate_role = "primary"`.
  - OpenRouter candidate `models` is always `[route_model]`.
  - Tests cover two, three, and more than five ordered routes.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/route_catalog_test.exs`

### Task 2.2: Make Retry Budget Reset Per Route

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/chat/runtime/response_retry_budget.ex`
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
- **Description**: Refactor strict schema retry flow so each route gets its own
  retry budget before moving to the next route.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Budget 0 produces one attempt per route.
  - Budget 1 produces two attempts per route.
  - Three routes with budget 1 produce at most six attempts for the phase.
  - Retry metadata includes route index and phase retry index.
  - A route's retry exhaustion moves to the next ordered route for retryable
    strict schema failures.
- **Validation**:
  - Add provider doubles for always-failing first route, retry-success route,
    and all-routes-fail cases.
  - `mix test test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`

### Task 2.3: Remove Missing-Content Candidate Fallback Special Case

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
- **Description**: Replace `openrouter_missing_content_candidate_retry?` with
  the same per-route retry/exhaustion policy used by other retryable strict
  schema failures.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - `missing_message_content` first retries the same route if budget remains.
  - After budget exhaustion, it moves to the next ordered route.
  - Metadata no longer says `route_candidate_fallback` for ordered-route
    behavior; it uses `route_retry` or `ordered_route_fallback`.
  - Refusal-present missing content remains terminal if that is the current
    safety behavior.
- **Validation**:
  - Focused missing-content tests.

### Task 2.4: Update Budget And Cost Accounting

- **Location**:
  - `lib/chatbot_hub_ve/llm/budget_policy.ex`
  - `lib/chatbot_hub_ve/usage.ex`
  - `test/chatbot_hub_ve/llm/budget_policy_test.exs`
- **Description**: Ensure budget checks and expected attempt ceilings reflect
  route-local retries instead of hidden model fallback arrays.
- **Dependencies**: Tasks 2.1 through 2.3.
- **Acceptance Criteria**:
  - Daily attempt cap and cost estimates account for `routes * (retry_budget + 1)`
    in a strict phase.
  - The check uses the exact one-model route candidate, not all fallback models.
  - Existing caps remain tenant-scoped.
- **Validation**:
  - Focused budget tests.

## Sprint 3: Add OpenRouter Response Healing For Strict Schema Requests

**Status**: Complete.

**Goal**: Explicitly request Response Healing for non-streaming OpenRouter
strict schema phases and audit that it was sent.

**Demo/Validation**:

- Strict planner and final-answer OpenRouter request bodies include
  `plugins: [%{"id" => "response-healing"}]`.
- Tool-only and streaming requests do not include the plugin.
- Attempt metadata and attempt I/O audit make plugin usage visible without
  exposing secrets or raw prompts.

**Completion Notes**:

- `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex` now
  hard-enables `response-healing` for strict non-streaming OpenRouter requests,
  avoids duplicates, removes it for streaming/non-strict calls, and supports an
  emergency `openrouter_response_healing: false` opt-out by sending the
  documented disabled plugin shape.
- `lib/chatbot_hub_ve/llm/structured_output_contract.ex` records
  `plugins_sent`, `plugin_ids`, and `response_healing_requested` without raw
  prompts or schema bodies.
- `lib/chatbot_hub_ve/operations/strict_schema_report.ex` respects explicit
  disabled plugin entries when reporting `response_healing_requested`.
- Provider tests confirm healed-like valid JSON continues through the normal
  provider response path and invalid/missing content remains a strict response
  failure for the existing retry/fallback engine.

### Task 3.1: Serialize Response Healing Plugin In RequestBuilder

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Add `plugins` serialization when the request is OpenRouter,
  non-streaming, and has a strict structured `response_format`.
- **Dependencies**: Sprint 2 can run in parallel if conflicts are managed.
- **Acceptance Criteria**:
  - Sends `plugins: [%{"id" => "response-healing"}]` by default for strict
    schema non-streaming OpenRouter calls.
  - Does not send the plugin for streaming requests.
  - Does not send the plugin for tool-only requests without `response_format`.
  - Allows an explicit opt-out in test or emergency runtime opts if needed.
  - Avoids duplicate plugin entries if callers pass plugins explicitly.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`

### Task 3.2: Add Plugin Proof To Strict Output Attempt Metadata

- **Location**:
  - `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
  - `lib/chatbot_hub_ve/llm/attempt_io_sanitizer.ex`
  - `test/chatbot_hub_ve/llm/structured_output_contract_test.exs`
  - `test/chatbot_hub_ve/llm/attempt_io_sanitizer_test.exs`
- **Description**: Record safe plugin request proof on attempts and keep the
  request-body `plugins` array visible in sanitized I/O audits.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Attempt metadata includes `response_healing_requested`, `plugins_sent`, and
    safe plugin ids.
  - Sanitized request JSON preserves plugin ids but still strips secrets.
  - Existing request-shape fields remain: `response_format_sent`,
    `structured_outputs_sent`, `provider_require_parameters`, `stream`.
- **Validation**:
  - Focused metadata and sanitizer tests.

### Task 3.3: Ensure Healing Runs Before App Validation

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `lib/chatbot_hub_ve/llm/provider_response_diagnostics.ex`
  - provider tests under `test/chatbot_hub_ve/llm/providers/`
- **Description**: Confirm the app validates the content returned by OpenRouter
  after plugin processing and treats remaining invalid output as normal strict
  schema failure.
- **Dependencies**: Tasks 3.1 and 3.2.
- **Acceptance Criteria**:
  - No local "healing" parser is added.
  - Provider response capture stores the sanitized provider body actually
    received after OpenRouter has processed the request.
  - Remaining invalid JSON, missing fields, missing content, truncation, or
    timeout still flow into retry/fallback.
- **Validation**:
  - Bypass tests with healed-like valid JSON and still-invalid JSON.

## Sprint 4: Phase-Local Retry Continuation

**Status**: Complete.

**Goal**: Preserve successful workflow phases and retry/fallback only the failed
strict phase where possible.

**Demo/Validation**:

- Planner success is not replayed when tool orchestration or final answer fails.
- Tool results and workflow state are reused safely when final answer retries.
- Manual retry remains available after terminal phase failure.

**Completion Notes**:

- `AttemptRunner.complete_phase/1` now gives planner, tool-orchestrator, and
  final-answer phases an explicit phase-scoped entrypoint while preserving the
  existing ordered-route retry engine and direct test coverage for
  `complete_phase_with_fallback/8`.
- Failed tool-orchestrator, after-tools planner, and final-answer attempts now
  receive safe `workflow_state_resume_*` metadata when a prior workflow state
  exists. Widget failures link to the latest tenant-scoped workflow-state
  snapshot id, phase, and hash without storing raw prompts, raw customer text,
  or raw tool payloads.
- Widget manual retry resumes the failed final-answer phase from the latest
  planner snapshot when the failed turn has no native tool rounds to
  reconstruct and no succeeded final answer. This avoids replaying the planner
  in the safe no-tool final-answer case while falling back to the full planned
  workflow for more complex states.
- Runtime tests prove final-answer contract retries keep
  `phase_call_index = 2` and increment `phase_retry_index`, tool-orchestrator
  failures preserve planner success, and widget manual retry completes with
  attempts `[planner, final_answer, final_answer]` instead of replaying the
  planner.

### Task 4.1: Characterize Current Phase Resumption Behavior

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- **Description**: Add characterization tests around planner success, tool
  success, final answer failure, and retry/fallback behavior.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Tests prove whether the current runtime already preserves prior phases or
    restarts too much.
  - Tests use provider doubles and do not spend live OpenRouter credits.
- **Validation**:
  - Focused runtime tests.

### Task 4.2: Route Attempts Through A Phase-Scoped Attempt Runner API

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
- **Description**: Make each model-facing phase call the ordered route/retry
  engine independently, with clear phase metadata and no whole-turn restart
  inside the route engine.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Each phase starts attempt numbering from the current turn sequence but uses
    phase-local `phase_retry_index` and route index metadata.
  - Successful planner and tool outputs are passed forward without recomputing.
  - Terminal failure contains all failed attempts for that failed phase.
- **Validation**:
  - Runtime phase tests.

### Task 4.3: Add Workflow Snapshot Linkage If Phase 44 Is Present

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `lib/chatbot_hub_ve/chat/workflow_state_snapshots.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `test/chatbot_hub_ve/chat/workflow_state_snapshots_test.exs`
- **Description**: When workflow-state snapshots are available, link failed
  phase attempts to the snapshot that was used to resume the phase.
- **Dependencies**: Task 4.2 and Phase 44 deployment status.
- **Acceptance Criteria**:
  - Snapshot references are tenant-scoped.
  - Snapshot metadata does not store raw prompts, raw customer text, or raw tool
    payloads.
  - Admin audit can see which safe state existed before a failed retry.
- **Validation**:
  - Snapshot tests or mark as deferred if Phase 44 is not deployed.

## Sprint 5: Model Catalog And Ordered Route Configuration

**Status**: Complete.

**Goal**: Allow the desired paid OpenRouter models to be configured in any
ordered route count while keeping model admission explicit and auditable.

**Demo/Validation**:

- Admin can save the target route list.
- Backend accepts more than five ordered routes.
- Unknown or unapproved route ids fail with useful validation errors.

**Completion Notes**:

- OpenRouter public model metadata was checked on 2026-05-28 for
  `deepseek/deepseek-v4-flash`, `google/gemini-3.1-flash-lite`,
  `openai/gpt-5.4-nano`, and `openai/gpt-oss-120b`. The two new model ids list
  the required strict runtime parameters and were added as `:strict_approved`
  paid OpenRouter models.
- Added provider-prefixed route ids
  `openrouter/deepseek/deepseek-v4-flash` and
  `openrouter/google/gemini-3.1-flash-lite`.
- Raised backend `live_llm_routes` validation from 5 to 10 and updated the
  legacy `live_llm_model` database check so the first selected route can be one
  of the new paid models while `live_llm_routes` remains the runtime source.
- Stopped passing `openrouter_model_fallbacks` from widget settings into
  `Workflow.chat_response_attrs/4` and removed the runtime
  `:openrouter_model_fallbacks` llm option.
- No paid live provider request was run in Sprint 5; provider-path conformance
  remains part of the later evaluation/observability work.

### Task 5.1: Refresh OpenRouter Model Metadata

- **Location**:
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `test/chatbot_hub_ve/llm/model_catalog_test.exs`
  - optional safe report fixture under `priv/benchmarks/`
- **Description**: Reconfirm current OpenRouter metadata for the target models
  and update local catalog entries.
- **Dependencies**: None, but should use current OpenRouter model metadata at
  implementation time.
- **Acceptance Criteria**:
  - Adds `deepseek/deepseek-v4-flash` only if supported parameters include the
    strict runtime set.
  - Adds `google/gemini-3.1-flash-lite` only if supported parameters include the
    strict runtime set.
  - Keeps or adjusts `openai/gpt-5.4-nano` based on an admission probe.
  - Pricing, context length, max completion tokens, route status, and route type
    are updated from current source data.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/model_catalog_test.exs`

### Task 5.2: Add Provider-Prefixed Routes

- **Location**:
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `test/chatbot_hub_ve/llm/route_catalog_test.exs`
- **Description**: Add route ids for any newly approved strict OpenRouter
  models.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Adds route ids in the `openrouter/<model-id>` format.
  - Route labels are concise and admin-readable.
  - `route_candidate_attrs/2` works for arbitrary-length ordered route lists.
- **Validation**:
  - Route catalog tests.

### Task 5.3: Set Ordered Route Count Cap To 10

- **Location**:
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `priv/repo/migrations/*_relax_widget_live_llm_routes_limit.exs`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Replace the current `max: 5` route validation with a cap of
  10 ordered routes. The UI should still make the expected 3 to 5 route usage
  obvious.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Ordered routes are normalized, deduped, and validated.
  - Empty route list remains invalid.
  - At most 10 ordered routes are accepted.
  - Helper text or summary copy makes clear that 3 to 5 routes is the expected
    normal operating range.
  - Database constraints still guarantee non-empty routes.
- **Validation**:
  - Widget settings tests and migration rollback/reapply locally.

### Task 5.4: Remove OpenRouter Model Fallback Settings From Effective Runtime

- **Location**:
  - `lib/chatbot_hub_ve/widget.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Stop passing `openrouter_model_fallbacks` into
  `Workflow.chat_response_attrs/4` and route catalog options.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Runtime attrs do not include `openrouter_model_fallbacks`.
  - Existing database column can remain temporarily for migration safety but is
    no longer used by runtime.
  - Public widget config still does not expose backend LLM settings.
- **Validation**:
  - Widget context tests.

## Sprint 6: Admin UX Split For Widget Experience And LLM Routing

**Status**: Complete.

**Goal**: Make the tenant admin screen clearer and fix route-saving behavior.

**Demo/Validation**:

- Admin sees two separate forms:
  - Widget experience
  - LLM routing
- Saving ordered routes updates persisted settings.
- Validation errors are visible under the relevant routing controls.
- No backend LLM controls are mixed into the widget appearance form.

### Task 6.1: Split LiveView Forms And Events

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Split `update_widget` into focused form events such as
  `update_widget_experience` and `update_llm_routing`.
- **Dependencies**: Sprint 5 can run in parallel with careful conflict handling.
- **Acceptance Criteria**:
  - Widget experience form owns enabled, position, colors, labels, welcome copy,
    locale, tone, avatar, and suggested prompts.
  - LLM routing form owns response mode, ordered routes, retry budget, tool
    rounds, context budget, reasoning controls, provider strategy, and daily
    cap.
  - Save buttons are named for the thing they save, for example
    "Save widget experience" and "Save LLM routing".
  - Viewer role cannot mutate either form.
- **Validation**:
  - LiveView tests for both events.

### Task 6.2: Remove OpenRouter Fallback Models UI

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Delete the "OpenRouter fallback models" textarea and the
  fallback provider strategy control.
- **Dependencies**: Task 6.1 and Sprint 2.
- **Acceptance Criteria**:
  - No field named `widget[openrouter_model_fallbacks]` is rendered.
  - The effective assistant workflow summary reports ordered route count, not
    OpenRouter fallback model count.
  - Audit metadata records ordered routes and retry budget, not hidden fallback
    models.
- **Validation**:
  - LiveView render assertions.

### Task 6.3: Fix Ordered Route Textarea Persistence

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
  - `test/chatbot_hub_ve/widget_test.exs`
- **Description**: Ensure changed ordered routes are parsed, validated,
  persisted, reloaded, and re-rendered after save.
- **Dependencies**: Tasks 6.1 and 6.2.
- **Acceptance Criteria**:
  - Saving a new multiline route list changes `widget_settings.live_llm_routes`.
  - Invalid routes show a field error and preserve the submitted textarea text.
  - Duplicates are deduped in order.
  - The success flash uses routing-specific copy.
- **Validation**:
  - LiveView submit tests and Widget context tests.

### Task 6.4: Add Browser QA For Admin Forms

- **Location**:
  - Browser QA harness or project-native LiveView/browser tests.
- **Description**: Run compact browser smoke for the tenant admin screen after
  native Mix checks.
- **Dependencies**: Tasks 6.1 through 6.3.
- **Acceptance Criteria**:
  - Desktop and mobile widths show no overlapping controls.
  - Long provider-prefixed route ids fit or wrap in textareas/selects.
  - Save buttons and validation errors are visible.
- **Validation**:
  - `mix precommit`
  - Token-efficient browser QA against `http://localhost:4000`.

## Sprint 7: Provider Routing Policy And Observability

**Status**: Complete.

**Goal**: Keep OpenRouter provider filtering explicit while measuring the right
performance and conformance signals.

**Demo/Validation**:

- Every strict attempt records provider selection, strict flags, plugin flags,
  retry/fallback semantics, finish reason, token counts, wall time, and failure
  class.
- No static provider ignore list is added without evidence.

### Task 7.1: Extend Attempt Metadata For Route-Local Semantics

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/llm/provider_path_events.ex`
  - `test/chatbot_hub_ve/llm/provider_path_events_test.exs`
- **Description**: Record route index, total configured route count,
  per-route retry index, retry budget, route exhaustion, and fallback reason.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Metadata distinguishes `route_retry`, `ordered_route_fallback`, and
    `terminal_phase_failure`.
  - Metadata no longer depends on `model_fallback` candidate role.
  - Provider path events can aggregate failures by route id and phase.
- **Validation**:
  - Attempt and provider-path tests.

### Task 7.2: Separate Latency, Throughput, And Truncation Signals

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider_response_diagnostics.ex`
  - `lib/chatbot_hub_ve/llm/provider_path_events.ex`
  - admin attempt detail read model/tests
- **Description**: Preserve wall time, provider elapsed time, output tokens,
  tokens per second when derivable, and finish reason as distinct fields.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - A slow 8-second attempt with many output tokens is not automatically labeled
    provider latency failure.
  - `finish_reason=length` remains truncation/schema failure.
  - OpenRouter percentile latency preferences remain disabled by default.
- **Validation**:
  - Diagnostics tests with short slow output and long high-token output.

### Task 7.3: Add Evidence-Based Provider Deny Guidance

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - optional admin provider statistics UI/tests
- **Description**: Document when to add provider `ignore` or `only` filters.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Requires repeated failures by provider path under correct strict request
    flags before adding a deny rule.
  - Requires a rollback path and a date-stamped reason.
  - Does not use latency alone unless product explicitly changes the policy.
- **Validation**:
  - Manual doc review.

## Sprint 8: Paid Live Probe Runner For Strict Schema Routes

**Status**: Complete.

**Goal**: Measure raw and healed strict schema success across the target route
matrix using paid OpenRouter attempts.

**Demo/Validation**:

- A staging-safe runner exercises planner and final-answer schema phases across
  the route matrix.
- The report shows raw strict success, healed strict success, cost, latency, TPS
  when available, selected provider path, and failure classes.

### Task 8.1: Add A Strict Schema Probe Task

- **Location**:
  - `lib/mix/tasks/openrouter.strict_schema_probe.ex`
  - `test/chatbot_hub_ve/operations/openrouter_strict_schema_probe_test.exs`
- **Description**: Add a controlled live-probe task that can run small paid
  requests for each candidate route and schema phase.
- **Dependencies**: Sprints 3, 5, and 7.
- **Acceptance Criteria**:
  - Supports dry-run and execute modes.
  - Supports `--routes`, `--phase planner,final_answer`, `--samples`, and
    `--healing on|off|both`.
  - Uses tenant-scoped runtime settings and budget guards.
  - Prints safe summaries only.
- **Validation**:
  - Unit tests for dry-run planning and safe report output.

### Task 8.2: Run The Candidate Matrix On Staging

- **Location**:
  - Staging command output captured as safe report artifact.
- **Description**: Execute at least 20 paid strict probes across required schema
  phases and target models.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Includes raw strict and healed strict modes where practical.
  - Includes planner and final-answer schemas.
  - Includes all target candidate routes that pass admission.
  - Does not exceed explicit live budget guard.
- **Validation**:
  - Safe report reviewed by operator.

### Task 8.3: Promote A Default Ordered Route Recommendation

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - optional seed or staging operator command notes
- **Description**: Choose the staging route order based on measured healed
  strict success, raw strict quality, failure classes, cost, and practical
  latency.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - Healed strict success is at least 90 percent for required schema phases.
  - No repeated `missing_message_content` on the recommended first route.
  - No repeated `finish_reason=length` under normal output budgets.
  - One full widget workflow succeeds end to end.
- **Validation**:
  - Staging widget QA session using the selected route list.

## Sprint 9: Migration Cleanup And Backward Compatibility

**Status**: Complete.

**Goal**: Remove or safely deprecate old fallback settings after runtime and UI
no longer use them.

**Completion Notes**:

- Removed `openrouter_model_fallbacks` and
  `openrouter_fallback_provider_strategy` from the active Widget schema,
  changeset casting/validation, default attrs, runtime `Workflow` attrs, and
  ordered-route candidate option passing.
- Added a reversible migration that drops the legacy fallback-model columns and
  constraints. Rollback recreates the columns with their previous safe defaults;
  historical per-tenant fallback values are intentionally not restored because
  ordered routes are now the only runtime fallback system.
- Admin LLM routing audit events continue to write ordered route count, ordered
  routes, retry budget, provider strategy, reasoning settings, context budget,
  and daily cap, without deprecated fallback metadata.

**Demo/Validation**:

- Existing tenants keep working after deploy.
- Rolling deploys do not crash if old settings still contain fallback models.
- New admin UI no longer writes old fallback fields.

### Task 9.1: Remove Legacy OpenRouter Fallback Model Settings

- **Location**:
  - `priv/repo/migrations/*_remove_openrouter_model_fallback_settings.exs`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve/widget.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `docs/llm-provider-evaluation.md`
- **Description**: Remove old OpenRouter fallback model settings from runtime,
  schema, admin UI, tests, docs, and database once the ordered-route runtime is
  deployed. Use a compatibility step only if the deployment sequence requires
  it.
- **Dependencies**: Sprints 2, 5, and 6.
- **Acceptance Criteria**:
  - `openrouter_model_fallbacks` no longer appears in runtime attrs, settings
    changesets, admin forms, admin audit metadata, or route candidate
    generation.
  - `openrouter_fallback_provider_strategy` is removed wherever it only served
    hidden fallback candidates.
  - Database column removal is production-safe and rollback is documented.
  - Old tenant fallback values do not affect runtime before or after removal.
- **Validation**:
  - Migration tests or local rollback/reapply.

### Task 9.2: Update Admin Audit Metadata

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Stop writing old fallback model data into new admin audit
  events and add route-local routing metadata.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - Audit events include ordered route count and ordered routes.
  - Audit events include retry budget and provider strategy.
  - Audit events do not include deprecated fallback models for new saves.
- **Validation**:
  - LiveView audit tests.

## Sprint 10: Final Verification And Staging Rollout

**Status**: Complete.

**Goal**: Prove Phase 45 works locally and on staging before selecting further
model/prompt tuning work.

**Completion Notes**:

- Focused Sprint 10 native checks passed with 76 tests and no failures.
- `mix precommit` passed with 605 tests and no failures after one transient
  ecommerce timeout-test failure was isolated by a passing focused rerun.
- Local admin browser QA passed `.qa/web/tests/admin-llm-routing.spec.mjs` on
  chromium, tablet, phone, and short-phone projects: 8/8 passed.
- Staging deploy of commit `630035c` required the documented direct-port
  maintenance path: the first deploy built/pushed the image but could not bind
  `34160` while the old app held the port, so the app was stopped and redeployed
  successfully. `/up` returned healthy after migrations.
- Staging migrations applied `20260528224329` and `20260530224808`, including
  the Sprint 9 cleanup migration that removes legacy fallback-model columns.
- The active staging tenant `ten_g6PuNsp2Cjaz4cpT` now persists the ordered
  route list `openrouter/google/gemini-3.1-flash-lite`,
  `openrouter/deepseek/deepseek-v4-flash`, then
  `openrouter/openai/gpt-oss-120b`, with retry budget 1 and daily cap 1000.
- The deployed staging strict-schema matrix passed 12/12 paid attempts across
  planner/final-answer phases and raw/healed modes. Raw strict success was 6/6;
  healed strict success was 6/6; no strict-schema failure labels were observed.
- Staging widget shell smoke passed on the real storefront, and a live widget
  `/turns/stream` interaction returned HTTP 200 with an assistant response and
  no retry or visible error controls. Safe audit report for
  `chat_sess__9oGxgHRnm146i1WtZVi6y7P` showed strict schema flags,
  `response_format`, `structured_outputs`, `provider.require_parameters`,
  Response Healing plugin proof, provider `Google`, and
  `hidden_model_fallback_count = 0`.

**Demo/Validation**:

- Local test suite passes.
- Staging route settings persist.
- Staging strict schema success target is met or failure classes are clearly
  reported.
- Admin UI is usable and no backend LLM settings leak to public widget config.

### Task 10.1: Run Focused Native Checks

- **Location**:
  - Relevant test files from Sprints 1 through 9.
- **Description**: Run focused ExUnit tests for route catalog, request builder,
  attempt runner, widget settings, admin LiveView, and strict schema reporting.
- **Dependencies**: All implementation sprints.
- **Acceptance Criteria**:
  - Focused tests pass.
  - No raw secrets or raw transcripts appear in test logs.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/route_catalog_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
  - `mix test test/chatbot_hub_ve/widget_test.exs`
  - `mix test test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`

### Task 10.2: Run Project Quality Gate

- **Location**:
  - Whole project.
- **Description**: Run the standard project precommit gate.
- **Dependencies**: Task 10.1.
- **Acceptance Criteria**:
  - `mix precommit` passes.
- **Validation**:
  - `mix precommit`

### Task 10.3: Run Admin Browser QA

- **Location**:
  - Tenant admin LiveView in local dev.
- **Description**: Run compact browser QA for the split forms and routing save
  flow.
- **Dependencies**: Task 10.2.
- **Acceptance Criteria**:
  - No overlapping controls.
  - Long route ids are readable.
  - Save and error flows work at desktop and mobile widths.
- **Validation**:
  - Token-efficient browser QA against `http://localhost:4000`.

### Task 10.4: Deploy And Validate Staging

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - staging runtime commands.
- **Description**: Deploy to staging, update the current tenant route list, run
  probes, and complete one widget workflow.
- **Dependencies**: Tasks 10.1 through 10.3.
- **Acceptance Criteria**:
  - LLM routing form persists the selected ordered routes.
  - Attempt I/O audit shows strict flags and Response Healing plugin requested.
  - Hidden model fallback candidates no longer appear.
  - End-to-end widget flow completes with strict schema output.
- **Validation**:
  - Staging strict schema report.
  - Staging widget QA session.

## Testing Strategy

- Unit tests for request construction:
  - strict schema sends `response_format`, `structured_outputs`, and
    `plugins=[{id: "response-healing"}]`;
  - streaming and tool-only requests do not send Response Healing;
  - one route sends one model.
- Unit tests for route catalog:
  - arbitrary ordered route list;
  - no `model_fallback` candidate;
  - route ids remain provider-prefixed.
- Runtime tests for attempt runner:
  - retry budget 0 and 1;
  - per-route retry reset;
  - all-routes-fail ceiling;
  - missing content, invalid JSON, invalid shape, truncation, timeout.
- Workflow tests:
  - planner success preserved after later phase failure;
  - failed final answer retries/falls back without planner replay where safe.
- Widget and LiveView tests:
  - split forms persist independently;
  - invalid route textarea preserves submitted text;
  - viewer role cannot mutate;
  - public widget config does not expose LLM routing.
- Live staging probes:
  - at least 20 paid strict schema probes across required phases and candidate
    routes;
  - raw and healed success measured separately;
  - one full widget workflow completed.

## Success Metrics

- Healed strict JSON Schema success is at least 90 percent for required planner
  and final-answer schema phases in staging probes.
- Raw strict success is measured and reported, even if not the promotion gate.
- No hidden OpenRouter model fallback candidate is generated.
- Three ordered routes with retry budget 1 produce at most six attempts for one
  failed strict phase.
- Ordered route textarea changes persist from the admin UI.
- Admin settings are split into Widget experience and LLM routing forms.
- Attempt audit proves `response_healing_requested=true` for strict
  non-streaming OpenRouter schema calls.
- No raw prompts, raw customer messages, raw provider credentials, widget
  tokens, or hidden reasoning are exposed in docs, logs, LiveView assigns, or
  reports.

## Potential Risks And Gotchas

- Response Healing can repair malformed JSON syntax, markdown wrappers, and
  nearby JSON extraction failures, but it will not fix missing semantic fields,
  missing message content, scalar output where an object is required, timeouts,
  or `finish_reason=length` truncation.
- Removing multi-model OpenRouter `models` arrays transfers model failover from
  OpenRouter to the app. This is desired for auditability, but tests must prove
  app-side fallback handles provider errors, rate limits, timeouts, and strict
  schema failures.
- `provider.require_parameters=true` proves parameter support only at routing
  admission. It does not guarantee the model/provider will semantically comply
  with every required schema field.
- Increasing the allowed ordered-route count can increase worst-case cost and
  latency. The cap is 10, with 3 to 5 routes expected for normal use, and the
  admin UI should show route count and retry budget clearly.
- `openai/gpt-5.4-nano` may require endpoint-specific token-parameter handling.
  Probe it before making it a default route.
- If Phase 44 workflow-state snapshots are not deployed, phase-local retry can
  still be implemented with in-memory state, but admin audit linkage will be
  less rich until Phase 44 lands.
- Existing database columns for fallback models may need a compatibility window
  before removal to avoid rolling deploy issues.

## Rollback Plan

- Runtime rollback:
  - Revert route catalog and attempt runner changes to the previous candidate
    generation behavior.
  - Disable Response Healing by setting the emergency request-builder opt-out
    if plugin behavior causes provider errors.
- UX rollback:
  - Revert LiveView form split while preserving the stored
    `live_llm_routes`.
  - Keep deprecated fallback columns if migration rollback would be risky.
- Data rollback:
  - If new model/route catalog entries prove unreliable, remove them from the
    admin route options and switch staging settings back to the last known good
    route list.
  - Do not delete attempt audit rows manually; let existing retention pruning
    expire them.
- Deployment rollback:
  - Roll back to the previous release with Kamal if strict schema failures or
    admin save regressions block staging workflows.

## Resolved Audit Decisions

- Ordered route cap: 10 routes. Expected normal usage is 3 to 5 routes.
- Response Healing: hard-enabled for all live OpenRouter strict schema calls.
- Legacy cleanup: remove legacy fallback model code, UX, UI, and database fields
  when required to simplify the project, with only the compatibility steps
  needed for a safe deployment.
