# Plan: Phase 49 Unified LLM Attempt Runtime

**Generated**: 2026-06-04
**Archived**: 2026-06-05
**Status**: Completed and archived after Sprint 8 audit, metadata-redaction
hardening, staging redeploy, and final OpenRouter QA.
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

## Completion Summary

Phase 49 is complete as of 2026-06-05.

Delivered outcomes:

- Added `LLM.AttemptPlan`, contract-failure classification, safe attempt-plan
  metadata, retry policy, and `LLM.AttemptRuntime`.
- Centralized provider errors, strict structured-output contract failures,
  bounded same-route retries, ordered-route fallback, and route pinning in the
  shared attempt runtime.
- Migrated planner and final-answer strict attempts to the shared runtime while
  keeping native tool attempts outside strict `response_format` mode.
- Migrated AgentMemory derivation and semantic validation attempts onto the
  same runtime model, with one safe reasoning-attempt record per runtime try.
- Added attempt-runtime diagnostics to assistant evaluation reports and staging
  QA output without exposing raw prompts, provider bodies, credentials, tokens,
  raw transcripts, or hidden reasoning.
- Completed staging Sprint 7 live OpenRouter QA, Sprint 8 full agent audit,
  required metadata-redaction hardening, final redeploy, and final live
  OpenRouter QA.

Final staging evidence:

- Final deployed audit-fix commit: `ba135b9704403ba01f58f3e4f87f868885897e81`.
- Final report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260605T114920Z-ten_g6PuNsp2Cjaz4cpT.json`.
- Final result: 5 completed cases, 0 failed cases, 22 total chat attempts, 17
  succeeded attempts, 5 failed attempts recovered by retry/fallback, 3
  same-route structured contract retries, 2 ordered-route fallbacks, 18 strict
  response-format attempts, 4 tool-call attempts, 0 mixed-contract attempts, and
  safe AgentMemory diagnostics.
- Final report safety scan was clean for OpenRouter key literals, bearer-token
  patterns, ChatbotHubVe token patterns, authorization keys, raw provider keys
  or bodies, raw response keys, and hidden reasoning keys.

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

## Sprint 7: Staging Deploy And Live OpenRouter Runtime QA

**Goal**: Deploy the Phase 49 unified attempt runtime to staging and capture a
bounded live OpenRouter QA report proving the runtime is observable and does
not require manual retry for normal assistant evaluation flows.

**Demo/Validation**:

- Staging runs the current committed Phase 49 code.
- Staging health and migrations are current.
- A dry-run proves the selected staging tenant, origin, route order, and budget
  are safe before spending OpenRouter credits.
- A bounded live OpenRouter report is written under `/tmp/assistant_evaluation/`
  and contains `attempt_runtime_review`, per-case
  `attempt_runtime_diagnostics`, route diagnostics, and latest AgentMemory
  reasoning-attempt diagnostics without raw prompts, provider payloads, tokens,
  credentials, authorization headers, raw customer messages, or hidden
  reasoning.

### Task 7.1: Pre-Deploy Local Readiness Check

- **Location**:
  - `docs/archive/phase-49-unified-llm-attempt-runtime-plan.md`
  - local git and Mix quality gates
- **Description**: Confirm the worktree is clean except for the Sprint 7 plan
  update, run a narrow local smoke if any code changed, and verify the latest
  Phase 49 commits are present before deploying.
- **Dependencies**: Sprint 6
- **Acceptance Criteria**:
  - Local worktree state is understood before deployment.
  - No unrelated changes are bundled into the staging deploy.
  - Any Sprint 7 code fixes, if needed, are validated locally before redeploy.
- **Validation**:
  - `git status --short`
  - `mix precommit` only if Sprint 7 changes code.

### Task 7.2: Deploy Current Phase 49 Build To Staging

- **Location**:
  - `config/deploy.yml`
  - `config/deploy.staging.yml`
  - staging host through Kamal
- **Description**: Deploy the current commit to staging, run the release
  migration flow, and verify the hub health endpoint before live QA.
- **Dependencies**: Task 7.1
- **Acceptance Criteria**:
  - Kamal deploy completes or the exact blocker is captured.
  - Staging `/up` returns a healthy response.
  - The deployed commit can be identified in the handoff.
- **Validation**:
  - `kamal deploy -d staging`
  - `curl -fsS http://82.39.186.26:34160/up`

### Task 7.3: Run Bounded OpenRouter Evaluation Dry-Run

- **Location**:
  - `lib/mix/tasks/assistant.evaluate.ex`
  - staging release command through Kamal
- **Description**: Run the Phase 49 dry-run command against the valid staging
  tenant and origin with tenant OpenRouter routes enabled and a bounded route
  limit.
- **Dependencies**: Task 7.2
- **Acceptance Criteria**:
  - Dry-run reports the expected tenant, origin, workflow contract, route mode,
    route ids, route multiplier, max provider requests, and remaining daily
    budget.
  - The dry-run does not print raw prompts, messages, provider payloads, tokens,
    credentials, or headers.
- **Validation**:
  - `kamal app exec -d staging --reuse "... assistant.evaluate ..."`

### Task 7.4: Run Live OpenRouter QA And Inspect Safe Report

- **Location**:
  - `/tmp/assistant_evaluation/`
  - `docs/deployment/staging-runbook.md`
- **Description**: Execute the bounded live OpenRouter QA run, capture the
  report path, inspect compact safe fields, and verify automatic retry/fallback
  diagnostics are represented. If no natural fallback occurs, verify that the
  report contains the diagnostic counters and note that forced fallback remains
  covered by local fake-provider tests from Sprints 4-6.
- **Dependencies**: Task 7.3
- **Acceptance Criteria**:
  - Live run completes or fails with a safe, actionable runtime reason.
  - Report contains `attempt_runtime_review.totals`,
    `attempt_runtime_review.retry_policies`,
    per-case `attempt_runtime_diagnostics.rows`, and route diagnostics.
  - AgentMemory reasoning-attempt diagnostics are visible for sessions that
    produced memory attempts; absence is explicitly reported if no worker ran
    during the bounded QA window.
  - No report/log snippets used in handoff contain provider credentials, widget
    tokens, raw prompts, raw provider bodies, raw customer messages,
    authorization headers, session tokens, or hidden reasoning.
- **Validation**:
  - Bounded live QA command with `--execute`
  - Compact JSON inspection of the written report

### Task 7.5: Fix, Redeploy, And Re-Run If Staging Finds A Defect

- **Location**:
  - Narrow module/test files identified by the failed QA
  - staging release through Kamal
- **Description**: If staging QA exposes a concrete Phase 49 defect, patch only
  that defect, run focused tests plus `mix precommit`, commit the fix, redeploy,
  and repeat Tasks 7.2-7.4.
- **Dependencies**: Task 7.4
- **Acceptance Criteria**:
  - Fixes are minimal, tenant-safe, and covered by local tests.
  - The final staging report proves the fixed behavior.
  - The Sprint handoff includes both the failed and successful safe report
    paths when applicable.
- **Validation**:
  - Focused Mix tests for the patch
  - `mix precommit`
  - Redeployed staging QA

## Sprint 8: Full Agent Audit And Final Redeploy

**Goal**: Run a full agent audit of the Phase 49 architecture, apply any
required hardening fixes, redeploy, and capture final staging proof for the
unified attempt runtime.

**Demo/Validation**:

- Audit findings are listed with severity, file/line evidence, and remediation
  status.
- Required fixes are implemented and locally validated.
- Staging is redeployed after audit fixes.
- Final OpenRouter staging QA report confirms live chat and AgentMemory
  observability remain safe after the audit.

### Task 8.1: Run Full Agent Architecture And Security Audit

- **Location**:
  - `lib/chatbot_hub_ve/llm/**`
  - `lib/chatbot_hub_ve/chat/runtime/**`
  - `lib/chatbot_hub_ve/agent_memory/**`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/**`
  - `docs/`
- **Description**: Review the complete Phase 49 implementation for tenant
  scoping, retry/fallback correctness, tool/strict separation, AgentMemory
  safety, metadata redaction, report safety, cost controls, and rollback
  posture.
- **Dependencies**: Sprint 7
- **Acceptance Criteria**:
  - Findings are ranked by severity.
  - Each finding has concrete file/line evidence.
  - False positives and accepted residual risks are explicitly labeled.
- **Validation**:
  - Manual audit report in the Sprint handoff or a dedicated docs artifact.

### Task 8.2: Implement Required Audit Fixes

- **Location**:
  - Narrow files identified by Task 8.1
- **Description**: Patch only issues required to make Phase 49 production-safe
  for staging and future production rollout.
- **Dependencies**: Task 8.1
- **Acceptance Criteria**:
  - No unrelated refactors.
  - Fixes preserve public widget/API contracts.
  - Sensitive metadata and report surfaces remain allowlisted.
- **Validation**:
  - Focused tests for each fix
  - `mix precommit`

### Task 8.3: Final Redeploy And QA Report

- **Location**:
  - staging through Kamal
  - `/tmp/assistant_evaluation/`
- **Description**: Redeploy after audit fixes, rerun the bounded Phase 49
  OpenRouter QA, and compare the final safe report with the Sprint 7 baseline.
- **Dependencies**: Task 8.2
- **Acceptance Criteria**:
  - Staging health check passes after redeploy.
  - Final report includes safe attempt-runtime and AgentMemory diagnostics.
  - No sensitive data appears in handoff snippets.
- **Validation**:
  - `kamal deploy -d staging`
  - `curl -fsS http://82.39.186.26:34160/up`
  - Bounded `assistant.evaluate --execute` report

## Final Audit And Staging Closure

Date: 2026-06-05

Audit scope:

- `lib/chatbot_hub_ve/llm/**`
- `lib/chatbot_hub_ve/chat/runtime/**`
- `lib/chatbot_hub_ve/agent_memory/**`
- `lib/chatbot_hub_ve/operations/assistant_evaluation/**`
- Phase 49 staging and deployment docs

Overall status: PASS after remediation.

Main risk found: attempt metadata redaction was key-based but not consistently
value-based for persisted chat and AgentMemory attempt metadata.

Highest-impact fix: both `LLM.Attempts` and
`AgentMemory.ReasoningAttempts` now redact token-like values, remove hidden
reasoning keys, trim metadata keys, bound strings to 500 characters, and bound
lists to 50 entries before persistence.

| Severity | Area | Finding | Evidence | Status |
|---|---|---|---|---|
| High | Attempt metadata privacy | Persisted chat and AgentMemory attempt metadata dropped sensitive key names, but allowed values under otherwise safe keys were only length-capped or preserved. A provider/runtime metadata value containing a bearer token, widget token, hidden reasoning key, or raw nested key could survive into Postgres and later reports. | Pre-fix affected paths were `LLM.Attempts.safe_metadata/1` and `AgentMemory.ReasoningAttempts.safe_metadata/1`. The fixed chat path is now value-redacted and hidden-reasoning aware at `lib/chatbot_hub_ve/llm/attempts.ex:324`, `lib/chatbot_hub_ve/llm/attempts.ex:368`, and `lib/chatbot_hub_ve/llm/attempts.ex:377`. The fixed AgentMemory path is now value-redacted and hidden-reasoning aware at `lib/chatbot_hub_ve/agent_memory/reasoning_attempts.ex:216`, `lib/chatbot_hub_ve/agent_memory/reasoning_attempts.ex:250`, and `lib/chatbot_hub_ve/agent_memory/reasoning_attempts.ex:263`. Regression tests are at `test/chatbot_hub_ve/llm/attempts_test.exs:143` and `test/chatbot_hub_ve/agent_memory/reasoning_attempts_test.exs:117`. | Fixed |

Reviewed no-change areas:

- Tenant scoping: chat attempts enforce tenant ownership before mutation in
  `LLM.Attempts.ensure_attempt_tenant/2`; AgentMemory reasoning attempts enforce
  tenant ownership before mutation and listing in `ReasoningAttempts`.
- Retry and fallback correctness: `AttemptRetryPolicy` keeps retry decisions
  pure, caps same-route retry budget, caps max attempts, and strips pinned route
  fields before ordered fallback. Chat runtime preserves the Sprint 13 fallback
  behavior by falling through from structured contract retry to ordered route
  fallback when remaining candidates exist.
- Strict/tool separation: OpenRouter request building does not add tools when a
  response format is present, and tests cover strict attempts and tool attempts
  as separate execution modes.
- AgentMemory runtime alignment: `ReasoningAttemptRunner` delegates execution to
  `LLM.AttemptRuntime`, persists one safe reasoning attempt per runtime try, and
  keeps raw prompts/messages/provider bodies out of attempt records.
- Report safety: assistant evaluation reports serialize safe aggregate fields,
  per-case route diagnostics, and attempt-runtime diagnostics without provider
  request bodies or response bodies.
- Cost controls: live QA and per-message/daily budget checks remain in
  `LLM.BudgetPolicy`; retry paths expose retry/fallback counters and provider
  request counts in reports.
- Rollback posture: Sprint 8 changes were code-only metadata sanitization and
  docs. No database migration or public widget/API contract change was made.

Required changes completed:

1. Fixed chat attempt metadata value redaction and hidden-reasoning filtering.
2. Fixed AgentMemory reasoning attempt metadata value redaction,
   hidden-reasoning filtering, string bounding, and list bounding.
3. Added focused regression tests for both persistence paths.

Accepted residual risks:

- Natural OpenRouter timeout/fallback behavior remains provider-state dependent.
  Local forced-failure tests and staging live reports are both required evidence.
- Attempt metadata remains diagnostic and allowlisted, but new future metadata
  keys still need review when added to avoid expanding sensitive surfaces.
- AgentMemory workers still rely on Oban retry boundaries plus bounded inner LLM
  retry budgets; this is acceptable while reports keep every provider attempt
  visible.

Validation:

- `mix test test/chatbot_hub_ve/llm/attempts_test.exs test/chatbot_hub_ve/agent_memory/reasoning_attempts_test.exs`
- Phase 49 focused slice:
  `mix test test/chatbot_hub_ve/llm/attempts_test.exs test/chatbot_hub_ve/llm/attempt_plan_metadata_test.exs test/chatbot_hub_ve/llm/attempt_runtime_test.exs test/chatbot_hub_ve/llm/attempt_runtime_contract_test.exs test/chatbot_hub_ve/llm/attempt_runtime_retry_test.exs test/chatbot_hub_ve/llm/attempt_runtime_route_pinning_test.exs test/chatbot_hub_ve/llm/attempt_retry_policy_test.exs test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs test/chatbot_hub_ve/agent_memory/reasoning_attempts_test.exs test/chatbot_hub_ve/agent_memory/reasoning_attempt_runner_test.exs test/chatbot_hub_ve/agent_memory/deriver_test.exs test/chatbot_hub_ve/agent_memory/acceptance_test.exs test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- `mix precommit`
- Staging deploy:
  `ba135b9704403ba01f58f3e4f87f868885897e81`
- Staging health and migrations:
  `/up` returned healthy and release migrations reported `Migrations already up`.
- Final staging OpenRouter report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260605T114920Z-ten_g6PuNsp2Cjaz4cpT.json`
- Final staging report safety scan: clean for OpenRouter key literals,
  bearer-token patterns, ChatbotHubVe token patterns, authorization keys, raw
  provider keys or bodies, raw response keys, and hidden reasoning keys.

Browser QA: not applicable. Sprint 8 changed backend metadata persistence,
tests, and documentation only.

## Testing Strategy

- Use fake providers and forced invalid structured responses for most retry and
  fallback tests.
- Keep OpenRouter live tests bounded and staging-only unless an operations probe
  explicitly asks for live validation.
- Test strict response-format attempts and tool-call attempts separately.
- Test AgentMemory derivation and validation with redacted event fixtures.
- Add tenant isolation assertions wherever attempt/runtime code loads chat
  sessions, memory sessions, attempts, routes, or reasoning attempts.
- Prefer focused tests per Sprint, then run `mix precommit` after code-changing
  Sprints. Staging-only Sprints must still record exact deploy, health, dry-run,
  and live-report commands/results.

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
- **Staging external-state drift**: Tenant routes, OpenRouter credits, semantic
  RAG health, catalog data, or staging secrets can change independently of the
  code. Sprint 7 must dry-run first and stop with the exact blocker when
  staging is not ready.
- **Natural fallback may not occur**: A healthy bounded OpenRouter run might not
  naturally trigger retry/fallback. Treat report shape and local forced-failure
  tests as proof of instrumentation, and record whether live fallback occurred
  naturally during the staging window.

## Rollback Plan

- Before Sprint 4, rollback is straightforward: remove the new runtime modules
  and tests because callers still use the old paths.
- After Sprint 4, rollback live chat by reverting the Sprint 4 commit and
  restoring planner/final-answer phase retry calls.
- After Sprint 5, rollback AgentMemory by reverting Sprint 5 and returning
  derivation/validation to direct `LLM.complete/2` calls plus Oban retries.
- After Sprint 7 or Sprint 8, rollback staging with the existing Kamal rollback
  process to the prior known-good image, then rerun the staging health check and
  bounded dry-run.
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
