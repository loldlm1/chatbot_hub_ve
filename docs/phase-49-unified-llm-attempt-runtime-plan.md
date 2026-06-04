# Plan: Phase 49 Unified LLM Attempt Runtime

**Generated**: 2026-06-04
**Estimated Complexity**: Critical / Security-Sensitive

## Overview

Phase 49 turns the retry/fallback lessons from Phase 48 and Honcho into one
Elixir-native LLM attempt runtime. The goal is to replace scattered
phase-specific retry behavior with a shared `LLM.AttemptPlan` model and a
shared contract-aware runner that can be used by live chat phases,
AgentMemory workers, and future specialist LLM jobs.

The current runtime is better than before, but retry ownership is split:

- `Chat.Runtime.AttemptRunner` owns chat route preparation, chat attempt audit,
  provider fallback, and some provider retry behavior.
- Planner and final-answer phases own post-response structured contract retry
  and ordered-route fallback for OpenRouter responses.
- AgentMemory derivation and semantic validation use strict structured outputs,
  but post-response contract failures currently mark the memory reasoning
  attempt failed and rely on outer Oban retries rather than the same bounded
  route fallback model used by live chat.
- Tool orchestration uses provider tool-call schemas and intentionally does not
  use strict `response_format` contracts.

Phase 49 should preserve the Phase 48 assistant behavior while making the
runtime simpler to reason about:

1. Build a small shared `LLM.AttemptPlan` data model inspired by Honcho's
   `AttemptPlan`.
2. Centralize retry/fallback decisions for provider errors and post-response
   structured contract failures.
3. Keep chat attempts and AgentMemory reasoning attempts tenant-scoped,
   auditable, and safe.
4. Keep provider prompts, raw provider bodies, tokens, credentials, raw
   transcripts, and browser-visible secrets out of logs, metadata, telemetry,
   audits, and memory tables.
5. Keep OpenRouter as the active production provider path and avoid adding a
   new provider abstraction or external service.

This plan does not add Honcho as a runtime dependency. The cloned Honcho repo at
`/home/loldlm/python_projects/honcho` remains an architectural reference only.

## Architecture Reference

Honcho concepts to copy into Phoenix-native code:

- Use one per-attempt plan that carries provider, model, fallback state, retry
  index, selected config, and execution mode.
- Keep provider selection and fallback stable for a single attempt.
- Treat structured-output validation failures as first-class retryable LLM
  failures when policy allows it.
- Keep tool-loop retries separate from strict response-format retries.
- Pin the selected provider/model for final streaming or terminal work once a
  fallback route wins, instead of accidentally bouncing back to primary.

Local Honcho files to inspect during implementation:

- `/home/loldlm/python_projects/honcho/src/llm/runtime.py`
- `/home/loldlm/python_projects/honcho/src/llm/api.py`
- `/home/loldlm/python_projects/honcho/src/llm/tool_loop.py`
- `/home/loldlm/python_projects/honcho/src/llm/structured_output.py`
- `/home/loldlm/python_projects/honcho/CLAUDE.md`

Local app files that define the current behavior:

- `lib/chatbot_hub_ve/llm.ex`
- `lib/chatbot_hub_ve/llm/router.ex`
- `lib/chatbot_hub_ve/llm/error.ex`
- `lib/chatbot_hub_ve/llm/request.ex`
- `lib/chatbot_hub_ve/llm/response.ex`
- `lib/chatbot_hub_ve/llm/route_catalog.ex`
- `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
- `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
- `lib/chatbot_hub_ve/chat/runtime/open_router_model_fallback_retry.ex`
- `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
- `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
- `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
- `lib/chatbot_hub_ve/agent_memory/deriver.ex`
- `lib/chatbot_hub_ve/agent_memory/acceptance.ex`
- `lib/chatbot_hub_ve/agent_memory/reasoning_attempts.ex`

## Prerequisites

- Read `AGENTS.md`, `docs/security.md`, `docs/architecture.md`, and
  `docs/planner-execution-discipline.md` before implementation.
- Treat this plan as critical/security-sensitive: execute one Sprint per batch,
  validate, commit, and hand off before continuing.
- Preserve the Phase 48 `AgentMemory` data model, context assembly behavior,
  tenant scoping, retention rules, and redaction rules.
- Preserve public chat/widget/API contracts unless a Sprint explicitly says
  otherwise.
- Do not add a new external provider, SDK, memory service, runtime dependency,
  or provider abstraction.
- Use existing `ChatbotHubVe.LLM`, OpenRouter route catalog, Oban, and Postgres
  boundaries.
- Do not persist raw prompts, raw provider requests/responses, authorization
  headers, provider keys, widget tokens, integration/admin tokens, raw customer
  messages, or full transcripts.

## Sprint 1: AttemptPlan Contract And Classification

**Goal**: Define the shared attempt-planning contract and classify retryable
failures without changing runtime behavior.

**Demo/Validation**:

- Run focused tests for the new plan and failure classification modules.
- Verify planner/final/tool/AgentMemory behavior is unchanged.
- Verify safe metadata contains no prompt, request body, response body, token,
  credential, or raw transcript keys.

### Task 1.1: Add AttemptPlan Data Model

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_plan.ex`
  - `test/chatbot_hub_ve/llm/attempt_plan_test.exs`
- **Description**: Add a small struct for one planned LLM attempt. It should
  carry provider, model, route ID, candidate route IDs, selected route metadata,
  attempt type, workflow phase, execution mode, retry policy, retry index,
  fallback state, response-format metadata, tool-mode metadata, token-budget
  hints, and safe audit metadata.
- **Dependencies**: None
- **Acceptance Criteria**:
  - Attempt plans can be built from current chat route/options data.
  - Attempt plans can be built from AgentMemory reasoning attempt input.
  - The struct does not carry raw prompts, raw messages, raw provider body, raw
    provider response, credentials, or tokens.
  - Tool mode and strict response-format mode are mutually explicit.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_plan_test.exs`

### Task 1.2: Add Contract Failure Classifier

- **Location**:
  - `lib/chatbot_hub_ve/llm/contract_failure.ex`
  - `test/chatbot_hub_ve/llm/contract_failure_test.exs`
- **Description**: Extract a shared taxonomy for structured-output failures:
  invalid JSON, invalid shape, missing fields, blank answer, unexpected tool
  calls, truncation, refusal, unsafe semantic validation output, and
  non-retryable policy failures.
- **Dependencies**: Task 1.1
- **Acceptance Criteria**:
  - Classifier covers the current retryable failures from
    `Chat.Runtime.AttemptRunner`.
  - Message refusal and policy/safety failures remain non-route-fallback
    failures.
  - AgentMemory derivation and validation contract failures can be classified
    without exposing candidate contents.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/contract_failure_test.exs`

### Task 1.3: Add Plan Metadata Sanitizer

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_plan_metadata.ex`
  - `test/chatbot_hub_ve/llm/attempt_plan_metadata_test.exs`
- **Description**: Add a helper that converts an attempt plan into safe metadata
  for `LLM.Attempts`, `AgentMemory.ReasoningAttempts`, telemetry, and eval
  reports.
- **Dependencies**: Task 1.1
- **Acceptance Criteria**:
  - Metadata includes route ID, requested provider/model, selected
    provider/model, retry policy, retry index, fallback state, workflow phase,
    attempt type, structured-output flags, and tool flags.
  - Metadata rejects or drops sensitive key fragments such as prompt, message,
    raw, request body, response body, credential, secret, token, header, and
    authorization.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_plan_metadata_test.exs`

## Sprint 2: Shared Attempt Runtime Skeleton

**Goal**: Create a shared runner that can execute one planned attempt and
surface normalized results, while leaving current chat and memory callers in
place.

**Demo/Validation**:

- Run fake-provider tests proving one planned attempt can succeed, fail with a
  provider error, and fail with a post-response contract error.
- Verify no live provider calls are required.
- Verify no current runtime caller has changed behavior yet.

### Task 2.1: Add AttemptRuntime Result Types

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_runtime.ex`
  - `test/chatbot_hub_ve/llm/attempt_runtime_test.exs`
- **Description**: Add result structs or tagged tuples for planned attempt
  execution: succeeded response, provider error, contract error,
  budget/capacity error, and terminal no-route error.
- **Dependencies**: Sprint 1
- **Acceptance Criteria**:
  - Results preserve `LLM.Response` and `LLM.Error` compatibility.
  - Results carry an `LLM.AttemptPlan`.
  - Results have safe metadata for audit and telemetry.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_runtime_test.exs`

### Task 2.2: Implement Single-Attempt Execution

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_runtime.ex`
  - `test/chatbot_hub_ve/llm/attempt_runtime_test.exs`
- **Description**: Execute a single planned attempt through the existing
  `LLM.prepare/2`, `LLM.complete_prepared/2`, and route catalog boundaries.
  This should not yet loop over retries.
- **Dependencies**: Task 2.1
- **Acceptance Criteria**:
  - Existing model admission, budget checks, provider pacing, route catalog, and
    OpenRouter structured-output request flags are preserved.
  - Runtime can be tested with fake provider responses.
  - The runner does not create chat attempts or AgentMemory reasoning attempts
    yet; persistence remains caller-owned in this Sprint.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_runtime_test.exs`

### Task 2.3: Add Contract Validator Callback Boundary

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_runtime.ex`
  - `test/chatbot_hub_ve/llm/attempt_runtime_contract_test.exs`
- **Description**: Let callers pass a validator function that receives an
  `LLM.Response` and returns `{:ok, normalized_response_or_output}` or
  `{:error, LLM.Error.t()}`. Use this for post-response structured contract
  validation without coupling the runtime to planner, final answer, or
  AgentMemory schemas.
- **Dependencies**: Task 2.2
- **Acceptance Criteria**:
  - Contract validation failure is represented as a normalized runtime result.
  - Validator errors are sanitized and classified through the Sprint 1
    classifier.
  - Tool attempts can skip strict response-format validation.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_runtime_contract_test.exs`

## Sprint 3: Retry And Ordered Route Fallback Engine

**Goal**: Move bounded retry and ordered-route fallback decisions into the
shared runtime.

**Demo/Validation**:

- Simulate primary invalid JSON, primary retry invalid JSON, and successful
  ordered-route fallback.
- Simulate provider timeout/rate-limit fallback.
- Simulate refusal and verify no route fallback occurs.

### Task 3.1: Add Retry Policy Engine

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_retry_policy.ex`
  - `test/chatbot_hub_ve/llm/attempt_retry_policy_test.exs`
- **Description**: Add a pure policy module that decides whether to retry the
  same selected route, fall through to remaining ordered routes, stop as
  terminal, or return non-retryable failure.
- **Dependencies**: Sprint 2
- **Acceptance Criteria**:
  - Policy consumes response retry budget exactly once per same-route retry.
  - Policy keeps refusal, safety, authorization, payment, budget exceeded, and
    content-too-large failures terminal unless explicitly configured otherwise.
  - Policy can handle both chat attempts and AgentMemory reasoning attempts.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_retry_policy_test.exs`

### Task 3.2: Implement Runtime Retry Loop

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_runtime.ex`
  - `test/chatbot_hub_ve/llm/attempt_runtime_retry_test.exs`
- **Description**: Add a bounded loop around single-attempt execution. The loop
  should produce a sequence of safe attempt results and a terminal success or
  failure result.
- **Dependencies**: Task 3.1
- **Acceptance Criteria**:
  - Same-route contract retry and ordered-route fallback both work.
  - Attempt plans retain retry index, retry policy, route ID, fallback state,
    and selected provider/model for every attempt.
  - Retry loops are bounded by configured budgets and route candidates.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_runtime_retry_test.exs`

### Task 3.3: Add Route Pinning For Terminal/Streaming Work

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_runtime.ex`
  - `test/chatbot_hub_ve/llm/attempt_runtime_route_pinning_test.exs`
- **Description**: Add a small pinning model so terminal work after fallback can
  keep the winning provider/model/route instead of re-resolving back to primary.
  This mirrors Honcho's pinned `AttemptPlan` behavior for final streaming.
- **Dependencies**: Task 3.2
- **Acceptance Criteria**:
  - Winning route can be exposed safely to callers.
  - Repeated terminal setup attempts reuse the pinned route when requested.
  - Pinning metadata is safe and auditable.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_runtime_route_pinning_test.exs`

## Sprint 4: Live Chat Runtime Migration

**Goal**: Replace planner/final-answer one-off retry handling with the shared
attempt runtime while preserving current chat behavior.

**Demo/Validation**:

- Planner strict schema retry/fallback still works.
- Final-answer strict schema retry/fallback still works.
- Tool orchestration still uses tool-call contracts and does not send strict
  `response_format` for tool attempts.
- Existing widget/chat QA scenarios still pass.

### Task 4.1: Add Chat Attempt Adapter

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/chat/runtime/chat_attempt_adapter.ex`
  - `test/chatbot_hub_ve/chat/runtime/chat_attempt_adapter_test.exs`
- **Description**: Add an adapter that maps chat runtime state into
  `LLM.AttemptPlan`, persists `LLM.Attempt` rows, captures context manifests,
  and marks attempts succeeded/failed based on shared runtime results.
- **Dependencies**: Sprint 3
- **Acceptance Criteria**:
  - Chat attempt metadata remains backward-compatible for reports and audits.
  - Structured-output audit capture still runs for strict planner/final
    attempts.
  - Tenant/session/user-message scoping remains enforced in the adapter.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/chat_attempt_adapter_test.exs`

### Task 4.2: Migrate Planner Phase

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
- **Description**: Replace planner-specific OpenRouter contract retry and
  ordered-route fallback calls with the shared runtime and planner validator.
- **Dependencies**: Task 4.1
- **Acceptance Criteria**:
  - Planner still sends strict `response_format` and OpenRouter
    `structured_outputs: true`.
  - Contract failures create failed attempts and retry/fallback through the
    shared policy.
  - Planner outputs still cannot write durable memory.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`

### Task 4.3: Migrate Final Answer Phase

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- **Description**: Replace final-answer-specific OpenRouter contract retry and
  ordered-route fallback calls with the shared runtime and final-answer
  validator.
- **Dependencies**: Task 4.2
- **Acceptance Criteria**:
  - Final answer still disables tools.
  - Recommendation presentation validation and public grounding metadata remain
    unchanged.
  - Failed strict output from the first route can fall through to the next
    ordered route without a manual retry.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`

### Task 4.4: Preserve Tool Orchestration Boundary

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
- **Description**: Ensure native tool orchestration keeps using tool-call
  schemas, `tool_choice`, and app-side validation while sharing only the safe
  provider retry parts of the new runtime if appropriate.
- **Dependencies**: Task 4.3
- **Acceptance Criteria**:
  - Tool attempts do not send strict `response_format`.
  - Tool attempts do not send `structured_outputs: true`.
  - Tool call validation, tool-round limits, and read-only e-commerce contract
    remain unchanged.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`

## Sprint 5: AgentMemory Runtime Migration

**Goal**: Move AgentMemory derivation and semantic validation onto the shared
attempt runtime so memory jobs get the same bounded contract retry/fallback
model as live chat.

**Demo/Validation**:

- Memory derivation invalid JSON can retry/fallback inside the worker attempt
  before the Oban job retries.
- Memory semantic validation invalid shape can retry/fallback without creating
  unsupported accepted memory.
- Summary and dream deterministic local attempts remain deterministic.

### Task 5.1: Add AgentMemory Attempt Adapter

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/reasoning_attempt_runner.ex`
  - `test/chatbot_hub_ve/agent_memory/reasoning_attempt_runner_test.exs`
- **Description**: Add an AgentMemory adapter for `LLM.AttemptRuntime` that
  creates and updates `AgentMemory.ReasoningAttempt` records with safe plan,
  retry, fallback, provider, model, token, latency, source, and schema metadata.
- **Dependencies**: Sprint 4
- **Acceptance Criteria**:
  - Reasoning attempts remain tenant/session scoped.
  - Safe metadata rules from `ReasoningAttempts` are preserved or strengthened.
  - Multiple runtime tries can be represented without losing the final
    successful sanitized output.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/reasoning_attempt_runner_test.exs`

### Task 5.2: Migrate Memory Derivation

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/deriver.ex`
  - `test/chatbot_hub_ve/agent_memory/deriver_test.exs`
  - `test/chatbot_hub_ve/agent_memory/workers/derive_memory_worker_test.exs`
- **Description**: Use the AgentMemory attempt adapter and shared runtime for
  `MemoryDerivationContract` LLM calls.
- **Dependencies**: Task 5.1
- **Acceptance Criteria**:
  - Memory derivation still sends strict `response_format` and
    `structured_outputs: true`.
  - Contract failures are classified and retried/fallen back through the shared
    policy.
  - Candidate memory is still only accepted after deterministic guardrails and
    semantic validation.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/deriver_test.exs`
  - `mix test test/chatbot_hub_ve/agent_memory/workers/derive_memory_worker_test.exs`

### Task 5.3: Migrate Semantic Validation

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/acceptance.ex`
  - `test/chatbot_hub_ve/agent_memory/acceptance_test.exs`
- **Description**: Use the AgentMemory attempt adapter and shared runtime for
  `MemoryValidationContract` LLM calls.
- **Dependencies**: Task 5.2
- **Acceptance Criteria**:
  - Semantic validation still judges only candidate refs and cannot create or
    rewrite memory content.
  - Validation contract failures do not promote memory.
  - Retry/fallback metadata is visible in safe reasoning attempt audits.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/acceptance_test.exs`

### Task 5.4: Confirm Deterministic Summary And Dream Boundaries

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/summarizer.ex`
  - `lib/chatbot_hub_ve/agent_memory/dreamer.ex`
  - `test/chatbot_hub_ve/agent_memory/summarizer_test.exs`
  - `test/chatbot_hub_ve/agent_memory/dreamer_test.exs`
- **Description**: Keep current summary and dream implementations local and
  deterministic, while documenting how future LLM-backed summaries/dreams would
  use the shared runtime.
- **Dependencies**: Task 5.3
- **Acceptance Criteria**:
  - Summary and dream still use `provider: "local"` and `model:
    "deterministic"`.
  - Their reasoning attempt metadata stays safe.
  - No new LLM cost is introduced for summary or dream.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/summarizer_test.exs`
  - `mix test test/chatbot_hub_ve/agent_memory/dreamer_test.exs`

## Sprint 6: Observability, Reports, And Runtime QA

**Goal**: Make the unified attempt runtime observable, auditable, and proven in
local and staging QA.

**Demo/Validation**:

- Assistant evaluation reports show attempt plan, retry policy, fallback route,
  and contract-failure information without raw prompts/responses.
- Local quality gates pass.
- Staging OpenRouter QA proves automatic retry/fallback for live chat and
  AgentMemory worker attempts.

### Task 6.1: Update Evaluation And Report Metadata

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/scoring.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/report.ex`
  - tests under `test/chatbot_hub_ve/operations/assistant_evaluation/`
- **Description**: Update reports to group attempt-runtime metadata across
  planner, final answer, tool attempts, and AgentMemory reasoning attempts.
- **Dependencies**: Sprint 5
- **Acceptance Criteria**:
  - Reports identify automatic same-route retries and ordered-route fallbacks.
  - Reports distinguish strict response-format attempts from tool-call attempts.
  - Reports do not include raw prompts, raw messages, raw provider bodies, or
    credentials.
- **Validation**:
  - `mix test test/chatbot_hub_ve/operations/assistant_evaluation`

### Task 6.2: Update Architecture And Security Docs

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Document `LLM.AttemptPlan`, shared attempt runtime,
  contract-failure retry/fallback, AgentMemory reasoning attempt integration,
  and safe metadata rules.
- **Dependencies**: Task 6.1
- **Acceptance Criteria**:
  - Docs explain where retry/fallback ownership now lives.
  - Docs explain the difference between strict structured-output attempts and
    tool-call attempts.
  - Docs state OpenRouter remains the current provider path and Honcho remains
    an architecture reference only.
- **Validation**:
  - Manual docs review.

### Task 6.3: Add Local Quality Gate And Regression Sweep

- **Location**:
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - `test/chatbot_hub_ve/agent_memory/eval_suite_test.exs`
  - existing focused tests from prior Sprints
- **Description**: Run focused chat, AgentMemory, structured-output, and
  evaluation tests, then the project precommit gate.
- **Dependencies**: Task 6.2
- **Acceptance Criteria**:
  - Planner/final-answer automatic route fallback is covered.
  - AgentMemory derivation/validation automatic route fallback is covered.
  - Tool attempts remain excluded from strict response-format mode.
  - `mix precommit` passes or exact limitations are documented.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat_response_test.exs`
  - `mix test test/chatbot_hub_ve/agent_memory/eval_suite_test.exs`
  - `mix precommit`

### Task 6.4: Staging Runtime QA

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `/tmp/assistant_evaluation/` reports
- **Description**: Deploy to staging, run bounded OpenRouter QA, and record a
  compact report proving live chat and AgentMemory workers use automatic
  retry/fallback without manual retry.
- **Dependencies**: Task 6.3
- **Acceptance Criteria**:
  - Staging migration/runtime state is current.
  - Live chat planner/final answer route fallback is visible in safe audit
    metadata when forced or simulated.
  - AgentMemory derivation/validation route fallback is visible in safe
    reasoning attempt metadata when forced or simulated.
  - No provider credentials, widget tokens, raw prompts, raw provider bodies,
    raw customer messages, or authorization headers appear in reports/logs.
- **Validation**:
  - Bounded staging QA report under `/tmp/assistant_evaluation/`.
  - Manual verification against a valid staging tenant.

## Testing Strategy

- Use fake providers and forced invalid structured responses for most retry and
  fallback tests.
- Keep OpenRouter live tests bounded and staging-only unless an operations probe
  explicitly asks for live validation.
- Test strict response-format attempts and tool-call attempts separately.
- Test AgentMemory derivation and validation with redacted event fixtures.
- Add tenant isolation assertions wherever attempt/runtime code loads chat
  sessions, memory sessions, attempts, routes, or reasoning attempts.
- Prefer focused tests per Sprint, then run `mix precommit` after Sprint 6.

## Potential Risks & Gotchas

- **Over-abstraction**: A generic provider framework would add complexity. Keep
  the runtime focused on current app needs: OpenRouter ordered routes, fake
  providers for tests, strict contracts, tools, and AgentMemory workers.
- **Double retry**: Oban retries and attempt-runtime retries can multiply cost.
  The shared runtime must keep inner retries bounded and make outer Oban retry
  behavior explicit.
- **Manual retry regression**: Moving code could accidentally remove the Sprint
  13 live-chat fallback fix. Sprint 4 must preserve planner/final automatic
  fallback before AgentMemory migration begins.
- **Tool/structured-output confusion**: Tools must remain outside strict
  `response_format` mode. Tests must assert `structured_outputs` is not sent for
  tool attempts.
- **Secret leakage**: Attempt-plan metadata can become a new leak path. Sprint 1
  must enforce metadata sanitization before runtime integration.
- **Cost growth**: Automatic retries improve reliability but can increase spend.
  Retry budgets and reporting must make every extra provider hit visible.
- **Audit compatibility**: Existing reports expect current attempt metadata.
  Chat adapters should preserve old fields while adding new plan fields.
- **AgentMemory acceptance safety**: Retried memory derivation/validation must
  never bypass deterministic guardrails, provenance checks, or semantic
  validation.

## Rollback Plan

- Before Sprint 4, rollback is straightforward: remove the new runtime modules
  and tests because callers still use the old paths.
- After Sprint 4, rollback live chat by reverting the Sprint 4 commit and
  restoring planner/final-answer phase retry calls.
- After Sprint 5, rollback AgentMemory by reverting Sprint 5 and returning
  derivation/validation to direct `LLM.complete/2` calls plus Oban retries.
- No destructive database migrations are expected. If a Sprint adds metadata
  fields later, keep them additive and nullable so rolling rollback is safe.
- Staging rollback uses the existing staging deployment rollback process and
  should preserve Phase 48 AgentMemory tables/data.

## Execution Discipline

- Execute one Sprint per batch because this plan touches tenant-scoped LLM
  attempts, provider calls, retry/fallback policy, safe audit metadata,
  AgentMemory workers, telemetry, and staging QA.
- Complete focused validation and one commit per Sprint.
- Stop and revise the plan if implementation shows that `AttemptRuntime` cannot
  preserve existing chat or AgentMemory behavior without expanding scope.
