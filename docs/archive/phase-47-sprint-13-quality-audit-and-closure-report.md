# Phase 47 Sprint 13 Quality Audit And Closure Report

Date: 2026-06-02

## Scope

Sprint 13 audited Phase 47 after the Sprint 12 staging blocker, fixed material
workflow issues, redeployed staging, and reran focused workflow, admin, widget,
and log-safety checks.

Phase 47 runtime under review:

- Canonical workflow contract: `planned_tool_answer`
- Planner stages: `initial_plan`, optional `evidence_review`, optional
  `terminal_decision`
- Max planner calls: `3` logical planner stages, with provider retry attempts
  recorded as separate LLM attempts
- Read-only ecommerce tool surface: catalog retrieval, product context, live
  facts

## Quality Audit Findings

### HIGH: Evidence-review planner failure ended the turn after valid tool evidence

- Evidence:
  - Sprint 12 live attempts `1024` and `1025` reached
    `planner -> tool_orchestrator -> evidence_review` with `search_catalog`,
    `5` server-side results, and successful live facts, then failed on
    `invalid_shape` followed by `receive_timeout`.
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex:408` previously linked
    the failed planner attempts and returned the failure directly from the
    post-tool planner path.
- Impact:
  - A valid tool round could still produce a failed widget turn when the
    post-tool planner response was malformed or the strict-output retry timed
    out.
  - The workflow did not loop forever, but it also did not reach the intended
    deterministic terminal decision path.
- Remediation:
  - Added a narrow evidence-review recovery path in
    `PlannedWorkflow.recover_after_tool_planner_failure/8`.
  - Recovery is allowed only for `evidence_review`, only while planner capacity
    remains, only for `:invalid_response` or `:timeout`, and only when actual
    tool evidence is present.
  - The fallback calls `WorkflowState.require_terminal_decision/2` and then
    runs the existing terminal-decision phase without opening another tool
    round.
- Test:
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs` covers
    malformed `evidence_review`, retry timeout, single tool round, terminal
    decision escalation, and completed final answer.

### MEDIUM: Planner retry failures could duplicate prior attempts and lose stage metadata

- Evidence:
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex:116` appended
    `prior_attempts ++ attempts` on failure even though retry failures can
    already include prior attempts.
  - Sprint 12 attempt `1025` had planner workflow metadata but no
    `planner_stage`, making the admin audit less clear.
- Impact:
  - Attempt lists could be inflated in failure paths, which affected
    `phase_call_index` and made audit timelines harder to trust.
  - Timeout retry attempts did not consistently carry the planner stage needed
    to audit the deterministic workflow.
- Remediation:
  - Added attempt de-duplication by persisted attempt id.
  - Added safe metadata annotation for failed planner attempts so
    `workflow_phase`, `planner_stage`, and `allowed_next_actions` remain
    visible in admin/audit views.
- Test:
  - The new planned workflow regression asserts attempt numbers remain
    contiguous and that both failed evidence-review attempts carry
    `planner_stage`.

### HIGH: Initial planner could fail before tools on post-tool-only query revision policy

- Evidence:
  - First Sprint 13 staging live smoke on commit `84446e5` failed attempt
    `1036` before tools with `workflow_phase=planner`,
    `planner_stage=initial_plan`, `contract_failure=query_revision_required`,
    and a valid OpenRouter `200` response.
  - The validator required `query_revision.revised_query` whenever
    `evidence_judgement=needs_refinement`, even though `query_revision` is a
    post-tool evidence-review concept.
- Impact:
  - A noisy initial planner response could fail the whole widget turn before
    the server had a chance to run catalog tools.
  - This was not the Sprint 12 post-tool blocker, but it was a material
    Phase 47 readiness issue found by the final staging pass.
- Remediation:
  - Changed `PlannerDecision.query_revision_required?/2` so a non-empty revised
    query is required only in `evidence_review`.
  - Updated the planner JSON-schema field description to make that stage
    ownership explicit.
  - Added an `initial_plan` prompt policy rule telling the planner that no tool
    evidence exists yet and `query_revision` should stay at `reason=none`.
- Test:
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs` now accepts the
    staging-shaped initial-plan output while preserving the evidence-review
    revised-query requirement.

### NO ACTION: Legacy workflow naming remains compatibility-only

- Evidence:
  - Active code references to `planned_answer` are limited to normalization,
    legacy profile mapping, old-data test coverage, and historical migrations.
  - Public/default paths continue to use `planned_tool_answer`.
- Impact:
  - No new production behavior or user-facing setting exposes `planned_answer`.
- Decision:
  - Keep the old-data normalization shim during rollout. Removing old migration
    history or persisted-value compatibility would add rollback risk without
    improving the new runtime.

### NO ACTION: Secret and raw prompt leakage audit found expected sanitizer/test fixtures only

- Evidence:
  - Grep for raw prompts, widget tokens, authorization headers, bearer strings,
    OpenRouter API keys, and ecommerce tokens found sanitizer modules, auth
    code, and explicit redaction tests.
  - The Sprint 13 code patch does not add logging, telemetry, rendered assigns,
    provider prompts, or token-bearing payloads.
- Impact:
  - No new leakage vector was identified in the Sprint 13 diff.
- Decision:
  - Keep existing sanitizer and browser-boundary tests as the enforcement path.

### NO ACTION: Provider usage accounting remains unchanged by the workflow fix

- Evidence:
  - Sprint 12 accounting checks passed for `openrouter_response`,
    `openrouter_generation`, and `missing_provider_usage`.
  - The Sprint 13 patch does not touch usage normalization,
    reconciliation workers, or daily rollup logic.
- Impact:
  - The terminal fallback may create a successful terminal/final-answer attempt
    after an evidence-review failure, but the failed retry still remains a
    failed attempt with its own usage source.
- Decision:
  - Re-run focused workflow and precommit checks; no accounting code change is
    needed for this Sprint.

### MEDIUM: Failed planner metadata annotation could overwrite earlier failed stages

- Evidence:
  - Final staging attempt `1047` showed an evidence-review prompt manifest, but
    its attempt metadata had been overwritten to `planner_stage=terminal_decision`
    after a later terminal-decision timeout merged prior failed attempts.
- Impact:
  - Runtime behavior was unchanged, but admin audit timelines could mislabel a
    prior failed attempt after a later planner failure.
- Remediation:
  - `PlannerPhase.annotate_failed_planner_attempts/5` now fills only missing
    `workflow_phase`, `planner_stage`, and `allowed_next_actions` metadata.
    Existing stage metadata is preserved.
- Test:
  - Added a planned-workflow regression where evidence-review fails, terminal
    decision also fails, and the evidence-review attempts retain their original
    `planner_stage`.

## Implemented Fixes

- `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - Recovers failed post-tool `evidence_review` planner attempts by requiring a
    `terminal_decision` when valid tool evidence exists and the failure is a
    strict output or timeout failure.
  - Preserves the failed attempts and prior planner/tool state for audit.
- `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - De-duplicates failure attempt lists.
  - Backfills missing safe planner-stage metadata on failed planner attempts
    without overwriting earlier failed stages.
- `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - Adds the Sprint 12 blocker regression and the failed-stage metadata
    preservation regression.
- `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - Makes revised-query enforcement stage-specific to `evidence_review`.
- `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - Adds an initial-plan policy rule to keep evidence-review-only fields
    quiet before tools.
- `test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - Covers the initial-plan staging failure shape and the retained
    evidence-review guard.

## Validation

Local result: PASS.

- `git diff --check`: passed.
- `mix format --check-formatted`: passed.
- `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`:
  `4 tests, 0 failures`.
- `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`:
  `6 tests, 0 failures`.
- `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`:
  `30 tests, 0 failures`.
- `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs test/chatbot_hub_ve/chat/prompt_builder_test.exs test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`:
  `59 tests, 0 failures`.
- `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs test/chatbot_hub_ve/chat/prompt_builder_test.exs test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`:
  `60 tests, 0 failures` after the metadata preservation fix.
- `mix precommit`: `692 tests, 0 failures`.
- `mix precommit`: `693 tests, 0 failures` after the initial-plan contract fix.
- `mix precommit`: `694 tests, 0 failures` after the metadata preservation fix.

## Staging Confirmation

Result: PARTIAL PASS / LIVE WORKFLOW NO-GO.

- Deployed commit `b6a8f7c` to staging, then redeployed the final amended
  Sprint 13 commit after the metadata preservation fix.
- Release migrations: already up.
- HTTP health:
  - `/up`: `200`
  - `/admin/login`: `200`
  - `/widget/v1/embed.js`: `200`
- Browser QA:
  - Admin economics: `1 passed`.
  - Staging widget storefront: `10 passed`, `10 skipped`.
  - Widget tool activity: `1 passed`, `3 skipped`.
  - Admin chat audit on latest live session: `1 passed`.
- Live OpenRouter workflow QA:
  - Default tool-smoke route `openrouter/openai/gpt-oss-120b` failed before
    tools on initial planner model conformance and receive timeout paths after
    the first code fix.
  - Tenant first route `openrouter/deepseek/deepseek-v4-flash` reached
    `initial_plan -> tool_orchestrator -> evidence_review/terminal_decision`
    with `search_catalog`, `5` server-side products, and
    `live_facts_status=succeeded`.
  - The live turn still failed because post-tool planner calls timed out with
    `receive_timeout` before the workflow could produce the final answer.
  - Latest inspected session: `chat_sess_R47x_AqKmIiAsqmTf44Idy4e`.
  - Latest inspected attempts: `1045` succeeded planner, `1046` succeeded
    tool orchestrator, `1047` and `1048` failed planner receive timeouts after
    valid tool evidence.

## Phase 47 Closure

Status at Sprint 13: not closed.

At Sprint 13, Phase 47 was not production-ready yet. The code-level Sprint 12
blockers were fixed and locally validated, the final staging deployment was
healthy, and browser/admin surfaces were passing. The remaining blocker was
live provider reliability in the post-tool planner path: valid tool evidence
was available, but terminal planner calls could still time out before a final
answer was produced.

Recommended next action at Sprint 13:

- Keep `planned_tool_answer` deployed on staging only.
- Open a follow-up provider-route resilience sprint focused on post-tool planner
  timeouts, route-order evaluation, and whether terminal-decision timeout should
  fail the turn, route-fallback across tenant routes, or emit a deterministic
  degraded clarification.

## Superseded Final Closure

Final status after Sprints 14 and 15: closed on 2026-06-02.

Sprint 14 added tenant-route evaluation mode and ordered-route timeout fallback
coverage, then deployed staging commit `a0f0288` and proved route-order
workflow QA. Sprint 15 added bounded route diagnostics and cost visibility,
then deployed staging commit `7087fed475267fd55d111449804dd82c30c65f35`.

Final Sprint 15 validation passed:

- Focused evaluator/CLI tests and `mix precommit` with `700` tests and `0`
  failures.
- Staging `/up`, migrations, and release-version checks.
- One cost-bounded tenant-route tool smoke with `search_catalog`, no
  planner/tool loop, and visible `route_diag` output.
- Sampled staging log scan with `errors=0` and `secret_like=0`.

Provider route ordering remains an operational tuning concern because provider
health is volatile. It is no longer a Phase 47 implementation blocker because
route health, timeout/fallback behavior, and provider actual cost are now
observable through evaluation diagnostics.
