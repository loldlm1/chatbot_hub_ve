# Plan: Phase 53 Agentic Workflow Capability Routing And Retry Economics

**Generated**: 2026-06-09
**Estimated Complexity**: Critical / Security-Sensitive
**Status**: Completed

## Overview

Phase 53 improves the planned assistant workflow after the June 9 staging
session showed expensive planner retries and a terminal
`grounding_validation` failure after an invalid add-to-cart style shopper
action. The goal is not to turn the assistant into a deterministic scripted
chatbot. Shopper-visible responses must remain LLM-authored.

This phase makes the workflow controller more agentic and more economical by
giving the model a clear, current capability state, routing unsupported current
capabilities into a valid LLM-authored final-answer path, and avoiding planner
retries when the failure class cannot be repaired by repeating the same planner
call.

The architecture direction is Hermes-like in the important ways: deterministic
control owns state, capabilities, tool inventory, retry classification,
compaction pressure, and telemetry; the LLM owns shopper-visible prose inside
those explicit boundaries.

Because this phase touches provider attempts, workflow state, retry policy,
admin diagnostics, prompt context, widget progress, tenant-scoped analytics,
and the read-only commerce contract, execute exactly one Sprint per batch.
Validate and commit each Sprint before moving to the next.

## Accepted Product Decisions

- Keep the assistant agentic. Do not return deterministic shopper-visible
  answers for unsupported actions.
- Deterministic code may classify capability state, retryability, evidence
  status, tool inventory, and validation failures, but final visible prose must
  be LLM-authored unless an existing hard terminal error path already requires a
  fixed public error.
- Do not add cart, checkout, order mutation, reservation, product mutation, or
  support handoff behavior in Phase 53.
- Do not hide future feature possibilities behind permanent global prompt
  prohibitions. Capability state should describe what this runtime can do now.
- The LLM should know its current tools and current unavailable capabilities
  through a safe capability manifest derived from runtime/tool configuration.
- Unsupported current capabilities should route to an LLM-authored limitation
  and assistance answer, not repeated planner retries and not unavailable tool
  search.
- Keep purchase/action invitations distinct from grounded facts. Future phases
  may add mutable commerce capabilities behind a new contract, but this phase
  preserves the current read-only contract.
- Retry policy must consider failure economics. Retrying malformed/truncated
  structured output can be useful; retrying the same planner path after a
  non-repairable capability/policy grounding failure is wasteful.
- Context-window pressure and cumulative provider spend are separate concerns
  and must be shown separately.
- Admin evidence, exports, and analytics must clarify whether a turn failed
  because of provider I/O, workflow routing, validation, retry exhaustion, or a
  non-repairable capability gap.
- Real staging widget QA must create fresh widget sessions/turns from the
  storefront widget and include invalid add-to-cart style prompts.

## Simple Workflow / Architecture Flux

```text
Shopper message
  |
  v
Create turn + workflow state
  |
  v
Build safe capability manifest
  - current tools
  - read-only contract version
  - unavailable mutable capabilities
  - context/spend pressure
  |
  v
Planner LLM
  |
  +--> tool_assessment
  |      |
  |      v
  |   Native read-only tools
  |      |
  |      v
  |   Evidence review planner
  |      |
  |      +--> more read-only tool work, if useful and within budget
  |      |
  |      +--> final_answer
  |
  +--> needs_clarification
  |      |
  |      v
  |   LLM-authored visible clarification
  |
  +--> capability_gap
  |      |
  |      v
  |   LLM-authored visible limitation + helpful read-only next step
  |
  +--> final_answer / safe answer_now
         |
         v
      Final-answer LLM when commerce/evidence/action boundary needs prose
         |
         v
Deterministic validation
  |
  +--> valid -> store message + complete turn
  |
  +--> repairable format/schema failure -> bounded retry/fallback
  |
  +--> non-repairable capability/evidence failure
         |
         v
      route once to capability-aware final-answer LLM or fail with clear evidence
```

## Success Criteria

- The invalid add-to-cart staging-style workflow no longer ends in unclear
  terminal `grounding_validation` after repeated planner attempts.
- Shopper-visible unsupported-current-capability responses are LLM-authored and
  aligned with the widget voice.
- Planner has an explicit, validated transition for current capability gaps
  instead of squeezing them into unsafe fast-path answers.
- Planner fast-path remains available for greetings, simple safe answers, and
  safe clarifications, but high-risk commerce/action territory routes to
  final-answer prose or tools.
- Retry policy distinguishes repairable structured-output failures from
  non-repairable capability/evidence failures.
- Provider spend on failed attempts is reduced in staging invalid-action flows.
- Admin turn/session pages show a readable failure/recovery chain:
  provider attempt, workflow stage, validation category, retry decision,
  recovery state, and terminal reason.
- Session and analytics views show context-window pressure separately from
  cumulative provider spend and failed-token share.
- Widget progress labels remain public-safe and reflect the new workflow states
  without exposing raw prompts, hidden reasoning, tool arguments, tool results,
  or customer text.
- Local focused tests, `mix precommit`, compact browser QA, and fresh staging
  widget QA pass.

## Non-Goals

- No deterministic shopper-visible unsupported-action answer.
- No cart, checkout, order, reservation, product mutation, or support handoff.
- No raw prompt, raw provider body, hidden reasoning, tool argument, tool
  result, credential, token, or full transcript exposure.
- No new frontend runtime, React, Vite, Shadow DOM, or widget protocol rewrite.
- No new external LLM orchestration dependency.
- No permanent broad ban on future mutable commerce features.
- No guarantee that cancellation or retry cutoff refunds already-sent provider
  requests.

## Prerequisites

- Read `AGENTS.md`, `docs/security.md`, `docs/architecture.md`, and
  `docs/planner-execution-discipline.md` before implementation.
- Preserve tenant scoping in contexts, queries, jobs, telemetry, admin views,
  widget APIs, and exports.
- Keep browser chat on widget credentials plus origin validation only.
- Store no raw prompts, raw transcripts, raw customer messages, or provider
  bodies for this phase.
- Preserve public widget contracts unless a Sprint explicitly extends them in a
  backward-compatible way.
- Use existing LLM behaviours and `Req` conventions. Do not add provider SDKs
  or HTTP clients.
- Use `mix precommit` at phase handoff unless the environment cannot support
  it.
- Use token-efficient browser QA for widget-facing changes after native checks.

## Architecture References

Local references:

- `AGENTS.md`
- `docs/security.md`
- `docs/architecture.md`
- `docs/planner-execution-discipline.md`
- `docs/archive/phase-52-workflow-reliability-ux-plan.md`
- `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
- `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
- `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
- `lib/chatbot_hub_ve/chat/planner_decision.ex`
- `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
- `lib/chatbot_hub_ve/chat/answer_claims.ex`
- `lib/chatbot_hub_ve/chat/prompts/contracts.ex`
- `lib/chatbot_hub_ve/llm/attempt_retry_policy.ex`
- `lib/chatbot_hub_ve/llm/contract_failure.ex`
- `lib/chatbot_hub_ve/llm/tools.ex`
- `lib/chatbot_hub_ve/admin_operations/failure_diagnosis.ex`
- `lib/chatbot_hub_ve/admin_operations/turn_workspace.ex`
- `lib/chatbot_hub_ve_web/live/admin/turns_live/show.ex`
- `lib/chatbot_hub_ve_web/live/admin/llm_attempts_live/show.ex`
- `assets/js/widget_frame.ts`

Hermes architecture references used for ideas only:

- `/home/loldlm/python_projects/hermes-agent/agent/error_classifier.py`
- `/home/loldlm/python_projects/hermes-agent/agent/iteration_budget.py`
- `/home/loldlm/python_projects/hermes-agent/agent/context_compressor.py`
- `/home/loldlm/python_projects/hermes-agent/agent/conversation_compression.py`
- `/home/loldlm/python_projects/hermes-agent/docs/observability/README.md`

## Sprint 1: Characterize The Current Failure And Action Space

**Goal**: Lock down the current invalid-action failure shape with tests and
safe diagnostics before changing architecture.

**Demo/Validation**:

- A focused test reproduces a planner fast-path answer that fails with
  unsupported `purchasability` or `store_policy` claims.
- The test records current retry behavior and provider attempt count.
- Existing read-only tool registration tests continue proving no cart/checkout
  tools exist.

### Task 1.1: Add current failure characterization tests

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
- **Description**: Reproduce the staging pattern where planner visible text
  enters current unsupported commerce-action territory and grounding validation
  rejects it.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Test asserts `contract_failure: unsupported_grounding_claims`.
  - Test asserts claim categories such as `purchasability` and `store_policy`
    are safe metadata only.
  - Test asserts no raw answer text or customer message is stored in failure
    metadata.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`

### Task 1.2: Document the current planner action gap

- **Location**:
  - `docs/phase-53-agentic-workflow-capability-routing-and-retry-economics-plan.md`
    or a follow-up implementation note if the plan is already frozen
- **Description**: Capture the finding that the planner has no explicit
  current-capability-gap transition and therefore may use fast-path prose for
  action territory that needs final-answer handling.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Note distinguishes unavailable current capability from permanent product
    restriction.
  - Note states shopper-visible response must remain LLM-authored.
- **Validation**:
  - Proofread changed docs.

### Task 1.3: Verify no cart/checkout tool path exists

- **Location**:
  - `test/chatbot_hub_ve/llm/tools_test.exs`
  - `lib/chatbot_hub_ve/llm/tools.ex`
- **Description**: Preserve and, if useful, expand tests proving current tool
  inventory is read-only and no planner/tool orchestrator path can dispatch
  unavailable mutable commerce tools.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Tests assert no `cart`, `checkout`, `order`, `reserve`, or mutation tool is
    registered for current runtime.
  - Tests avoid hard-coding future feature impossibility; they only assert the
    current contract.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/tools_test.exs`

### Sprint 1 Current Architecture Finding

The June 9 staging-shaped failure is a planner action-space and retry-economics
gap, not evidence that the backend attempted a cart mutation. Current tool
inventory is read-only, but the planner can still produce fast-path visible
prose in commerce-action territory. Deterministic grounding then rejects that
prose as unsupported `purchasability`, `price`, `availability`, or
`store_policy` claims, and current retry policy may spend another planner
attempt before terminal failure.

Phase 53 must treat this as an unavailable-current-capability routing problem,
not as a permanent product restriction and not as a reason to return scripted
backend answers. The target path is: deterministic workflow state classifies
the current capability gap, then an LLM-authored final-answer phase writes the
shopper-visible limitation and helpful read-only next step.

## Sprint 2: Runtime Capability Manifest

**Goal**: Build a safe, generated capability manifest that tells the planner
and final-answer phase what this runtime can and cannot do now.

**Demo/Validation**:

- Planner prompt manifests include a safe capability layer.
- The capability layer is generated from current runtime/tool settings and
  contract version.
- No raw secrets, tokens, prompts, customer messages, or unavailable tool
  arguments are exposed.

### Task 2.1: Add a capability manifest domain module

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/capability_manifest.ex`
  - `test/chatbot_hub_ve/chat/runtime/capability_manifest_test.exs`
- **Description**: Add a pure module that returns current safe capability facts:
  workflow contract, read-only commerce mode, tool names/categories, mutable
  commerce capability availability, and recommended handling hints.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Manifest is tenant/runtime scoped.
  - Manifest derives tool availability from existing tool/runtime settings.
  - Manifest differentiates `currently_unavailable` from `never_allowed`.
  - Manifest includes safe hashes/counts for audit without raw sensitive data.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/capability_manifest_test.exs`

### Task 2.2: Add prompt layer support for capability state

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/prompts/workflow_layers.ex`
  - `lib/chatbot_hub_ve/chat/prompt_layer_registry.ex`
  - `test/chatbot_hub_ve/chat/prompt_manifest_test.exs`
  - `test/chatbot_hub_ve/chat/prompt_layer_registry_test.exs`
- **Description**: Add a compact deterministic prompt layer that renders the
  safe capability manifest for planner and final-answer phases.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Layer token estimates are bounded.
  - Layer is visible in prompt manifests with source totals reconciled.
  - Layer does not duplicate broad global prompt restrictions.
  - Owner prompt preview remains safe and accurate.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_manifest_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_layer_registry_test.exs`

### Task 2.3: Add admin evidence for capability manifest

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/prompt_evidence.ex`
  - `lib/chatbot_hub_ve_web/components/admin_components.ex`
  - `test/chatbot_hub_ve/admin_operations/prompt_evidence_test.exs`
- **Description**: Surface the capability layer in prompt evidence as safe
  structured metadata.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Owner/admin can tell which capabilities were advertised to the LLM.
  - Evidence clearly says these are current runtime capabilities, not permanent
    future feature restrictions.
  - No raw dynamic prompt content appears outside approved preview paths.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations/prompt_evidence_test.exs`

## Sprint 3: Planner Capability-Gap Action

**Goal**: Give the planner an explicit validated transition for unsupported
current capabilities so the workflow can stay agentic without unavailable tool
search or unsafe fast-path prose.

**Demo/Validation**:

- Planner can return `capability_gap`.
- `capability_gap` routes to final-answer LLM prose with capability state.
- The visible response is not generated deterministically by backend code.

### Task 3.1: Extend planner decision schema safely

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Add `capability_gap` or equivalent to the planner action
  schema and validation. Keep backwards compatibility with existing actions.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - The new action is accepted only when allowed by server-provided stage state.
  - Decision safe metadata records capability gap category without raw message
    text.
  - Structured output schema remains provider-safe after unsupported keyword
    stripping.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`

### Task 3.2: Add workflow-state transition support

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`
- **Description**: Let workflow state track capability-gap decisions and route
  them to final-answer composition instead of tool orchestration.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Compact snapshots include safe capability-gap metadata.
  - Allowed next actions are stage-aware and bounded.
  - Context renderings remain under phase character budgets.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`

### Task 3.3: Route capability gaps to final-answer LLM

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
- **Description**: When planner returns the new action, call the final-answer
  phase with capability manifest, workflow state, and any safe evidence instead
  of completing via deterministic text or searching unavailable tools.
- **Dependencies**: Tasks 3.1 and 3.2.
- **Acceptance Criteria**:
  - The final visible response comes from the LLM final-answer phase.
  - No unavailable commerce tool is called.
  - The final-answer phase receives enough state to answer helpfully inside the
    current read-only contract.
  - Attempts and workflow steps make the route understandable in admin.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`

## Sprint 4: Fast-Path And Grounding Boundary Alignment

**Goal**: Keep planner fast-path useful for simple safe turns while preventing
high-risk commerce/action territory from becoming planner-only visible text.

**Demo/Validation**:

- Greetings and safe clarifications still complete cheaply.
- Cart/purchase/store-policy action territory routes to final-answer prose.
- Tests resolve the existing contradiction between prompt policy and cart-like
  visible wording.

### Task 4.1: Classify high-risk planner fast-path text

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/chat/answer_claims.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
  - `test/chatbot_hub_ve/chat/answer_claims_test.exs`
- **Description**: Split current claim validation into categories that can
  identify purchase-action invitation, grounded purchasability fact, store
  policy claim, and limitation wording.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Limitation wording is allowed.
  - Grounded facts remain allowed when evidence supports them.
  - Planner fast-path action invitations in current unsupported capability
    territory do not complete as planner-only answers.
  - Safe metadata includes categories/counts only.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/answer_claims_test.exs`
  - `mix test test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`

### Task 4.2: Route fast-path boundary failures instead of terminal failure

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
- **Description**: Convert selected non-repairable planner fast-path boundary
  failures into workflow routing signals that lead to final-answer LLM prose.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Backend does not return deterministic visible prose.
  - Planner-only text that fails current capability boundary does not mark the
    whole turn failed when a final-answer recovery path is available.
  - Admin metadata records `capability_gap_recovered` or equivalent safe state.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`

### Task 4.3: Preserve future feature compatibility

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompts/contracts.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Ensure prompt wording describes current runtime capability
  state rather than permanently banning planned future mutable commerce
  features.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Current read-only contract remains clear.
  - Future mutable capability expansion can be introduced through a new
    capability manifest/contract version.
  - Tests cover the rendered language at a structural level without brittle
    full-prompt assertions.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

## Sprint 5: Retry Economics Classifier

**Goal**: Stop spending repeated provider attempts on failures that are not
likely to be repaired by retrying the same planner path.

**Demo/Validation**:

- Retry decisions distinguish repairable structured-output failures from
  non-repairable capability/evidence failures.
- Invalid add-to-cart style flows use fewer failed provider tokens in tests.
- Route fallback remains available for failures where another route may help.

### Task 5.1: Extend contract failure classification

- **Location**:
  - `lib/chatbot_hub_ve/llm/contract_failure.ex`
  - `test/chatbot_hub_ve/llm/contract_failure_test.exs`
- **Description**: Add safe sub-classification for unsupported grounding
  failures, including repairable wording, unsupported current capability,
  unsupported store policy, and unsupported evidence fact.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Existing `failure_category` values remain stable for historical reports.
  - New metadata is additive and safe.
  - No raw answer text or customer message is stored.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/contract_failure_test.exs`

### Task 5.2: Update attempt retry decisions

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt_retry_policy.ex`
  - `test/chatbot_hub_ve/llm/attempt_retry_policy_test.exs`
- **Description**: Make retry/fallback decisions use the new failure economics.
  Keep retries for malformed/truncated outputs and stop/reroute for
  non-repairable capability/evidence failures.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - `invalid_json`, missing fields, blank/truncated response still get bounded
    retry/fallback.
  - Unsupported current capability failures do not consume repeated planner
    same-route retries.
  - Decisions include safe `response_retry_decision` and terminal/recovery
    reason metadata.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/attempt_retry_policy_test.exs`

### Task 5.3: Add turn-level failed-token guardrails

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/chat/runtime/chat_attempt_runtime_adapter.ex`
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
- **Description**: Add a conservative per-turn failed-attempt token budget or
  failed-attempt count guard that prevents runaway planner spending while still
  allowing one useful repair path.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Guardrails are configurable via runtime opts or tenant settings where
    appropriate.
  - Default preserves normal happy-path workflows.
  - Guardrail failures are diagnosed as retry economics, not provider outage.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`

## Sprint 6: Context Window And Provider Spend Meters

**Goal**: Give admins clear, separate visibility into context compaction
pressure and cumulative provider spend.

**Demo/Validation**:

- Session/turn admin shows context-window pressure separately from provider
  spend pressure.
- Latest staging-style sessions make it obvious when context is healthy but
  retry spend is high.

### Task 6.1: Add safe context-pressure read model

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/turn_workspace.ex`
  - `lib/chatbot_hub_ve/admin_operations/session_workspace.ex` if present, or
    the existing session workspace module
  - `test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`
- **Description**: Expose retained context tokens, compaction threshold,
  hard cap, budget mode, and current pressure percent from existing safe
  context-budget data.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Read model never exposes raw transcript or prompt text.
  - Missing thresholds degrade to `unknown`, not misleading zeroes.
  - Values reconcile with prompt budget profiles where available.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`

### Task 6.2: Add safe provider-spend read model

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/llm_attempt_audit.ex`
  - `lib/chatbot_hub_ve/admin_operations/turn_workspace.ex`
  - `test/chatbot_hub_ve/admin_operations/llm_attempt_audit_test.exs`
- **Description**: Aggregate total provider tokens, failed-attempt tokens,
  failed-token share, attempt counts, phase spend, and most expensive turn.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Spend metrics are tenant-scoped.
  - Failed-token share is visible.
  - Provider actual costs and estimated costs stay separate.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations/llm_attempt_audit_test.exs`

### Task 6.3: Render admin meters

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/components/admin_components.ex`
  - relevant session admin LiveView/components
- **Description**: Render two compact meters: `Context window` and
  `Provider spend`. Avoid a single ambiguous bar.
- **Dependencies**: Tasks 6.1 and 6.2.
- **Acceptance Criteria**:
  - Meters are responsive and readable in dense admin pages.
  - Labels explain the difference between compaction pressure and cumulative
    spend.
  - No nested card layout or noisy decorative styling.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/live/admin/turns_live_test.exs` if
    present, or the closest existing admin LiveView/component tests.

## Sprint 7: Failure Diagnosis And Export Clarity

**Goal**: Make the admin failure narrative match what actually happened across
planner, tools, validation, retry decisions, and recovery.

**Demo/Validation**:

- A failed staging-style turn shows a timeline like:
  timeout -> fallback -> unsupported claim -> retry/reroute -> terminal or
  recovered final answer.
- Safe export includes enough structured evidence for human and agentic audit.

### Task 7.1: Extend failure diagnosis categories

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/failure_diagnosis.ex`
  - `test/chatbot_hub_ve/admin_operations/failure_diagnosis_test.exs`
- **Description**: Add diagnosis rules for capability-gap routing,
  non-repairable grounding, retry economics stop, and recovered
  final-answer fallback.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - `workflow_step_failed` no longer hides a more specific grounding/retry
    economics diagnosis when safe evidence exists.
  - Recovery state clearly says recovered, unrecovered, or advisory-only.
  - Existing diagnosis rules keep stable labels unless intentionally extended.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations/failure_diagnosis_test.exs`

### Task 7.2: Add workflow timeline evidence

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/turn_workspace.ex`
  - `lib/chatbot_hub_ve_web/live/admin/turns_live/show.ex`
  - `test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`
- **Description**: Build a concise safe timeline from workflow steps,
  attempts, snapshots, validation categories, retry decisions, and recovery
  decisions.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Timeline is ordered by workflow step/attempt time.
  - Timeline does not require reading raw metadata to understand the failure.
  - Timeline avoids raw customer text, raw model text, prompts, and provider
    bodies.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`

### Task 7.3: Extend sanitized exports and analytics

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve/admin_operations/analytics.ex` if present, or the
    existing analytics module
  - `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Export capability-gap, retry-economics, context-pressure,
  provider-spend, recovery, and timeline fields in safe aggregate form.
- **Dependencies**: Tasks 7.1 and 7.2.
- **Acceptance Criteria**:
  - Exports preserve the safe JSON contract.
  - Analytics distinguish provider failures, workflow failures, recovered
    capability gaps, user-visible turn failures, and retry-economics stops.
  - No raw prompt/message/provider body appears in exported content.
- **Validation**:
  - `mix test test/chatbot_hub_ve/admin_operations_test.exs`

## Sprint 8: Widget Workflow Trail Alignment

**Goal**: Show smoother public-safe workflow status that reflects the new
capability and retry paths without exposing internals.

**Demo/Validation**:

- Widget progress trail feels active during long workflows.
- Capability-gap final-answer path has a natural progress sequence.
- Retry cutoff or validation reroute does not look stuck on "Pensando...".

### Task 8.1: Extend safe backend progress events

- **Location**:
  - `lib/chatbot_hub_ve/chat/turn_events.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/turn_stream_controller.ex`
  - `test/chatbot_hub_ve/chat/turn_events_test.exs`
- **Description**: Add public-safe progress labels/events for capability
  review, evidence validation, answer preparation, long wait, and recovery
  without exposing reasoning or raw workflow details.
- **Dependencies**: Sprint 7.
- **Acceptance Criteria**:
  - Events include stable public codes and localized display text.
  - Events never include raw prompts, raw messages, tool arguments, tool
    results, hidden reasoning, or provider errors.
  - Existing SSE event shape stays backward-compatible.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/turn_events_test.exs`
  - Relevant widget controller/stream tests.

### Task 8.2: Update widget progress rendering

- **Location**:
  - `assets/js/widget_frame.ts`
  - existing widget tests or `.qa/web` smoke harness
- **Description**: Render the new public workflow trail inside the chat
  bubble/status area. Keep `Detener` available while running and avoid retry
  before terminal state.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Progress labels are concise, Spanish, and aligned with widget design.
  - Long-wait timers support the product preference of later escalation, while
    regular workflow trail keeps the wait from feeling frozen.
  - Timers, abort controllers, and event listeners still clean up on teardown.
- **Validation**:
  - Asset/build tests if configured.
  - Compact token-efficient browser QA against local server.

### Task 8.3: Add frontend regression smoke

- **Location**:
  - `.qa/web/tests` or existing browser QA harness
- **Description**: Add a compact smoke that verifies normal progress,
  capability-gap progress, terminal error, cancel, and retry visibility.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - No duplicate retry while a turn is running.
  - No stuck "Pensando..." after progress events arrive.
  - No console errors or failed widget requests.
- **Validation**:
  - `npm --prefix .qa/web run test:<target>` or the project-specific browser
    QA command documented in the handoff.

## Sprint 9: Context Compaction Semantics And Recovery Audit

**Goal**: Align context compaction semantics with the agentic workflow so stale
history helps as reference without hijacking the latest shopper turn.

**Demo/Validation**:

- Compacted summaries are treated as reference/background.
- Latest shopper message and current capability manifest remain authoritative.
- Admin can see when context pressure is low but provider spend is high.

### Task 9.1: Audit and tighten compaction summary semantics

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/context_budget.ex`
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `lib/chatbot_hub_ve/chat/prompts/workflow_layers.ex`
  - relevant context/AgentMemory tests
- **Description**: Review current compaction/AgentMemory prompt layers and add
  reference-only semantics where stale summaries could be interpreted as active
  instructions.
- **Dependencies**: Sprint 8.
- **Acceptance Criteria**:
  - Latest shopper message wins over stale summary references.
  - Current capability manifest wins over old conversation summaries.
  - Tests cover a stale cart/purchase reference after compaction.
- **Validation**:
  - Focused AgentMemory/context-budget tests.

### Task 9.2: Add compaction pressure QA fixtures

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`
- **Description**: Add tests proving context pressure and provider spend
  reporting remain correct across compacted and non-compacted sessions.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - Context pressure does not inflate cumulative provider spend.
  - Provider spend does not imply compaction pressure.
  - Safe admin/export fields remain bounded.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve/admin_operations/turn_workspace_test.exs`

## Sprint 10: Local Quality Gate And Staging Widget QA

**Goal**: Prove the new agentic workflow path locally and on staging with fresh
real widget sessions.

**Demo/Validation**:

- Local test suite and browser QA pass.
- Staging widget invalid add-to-cart flow completes with LLM-authored safe
  prose, no unavailable tool call, and reduced failed-attempt spend.
- Admin/export correlation explains the workflow.

### Task 10.1: Run focused local validation

- **Location**:
  - Test suite and changed modules
- **Description**: Run all focused tests from prior Sprints, then `mix
  precommit`.
- **Dependencies**: Sprints 1-9.
- **Acceptance Criteria**:
  - Focused tests pass.
  - `mix precommit` passes or exact limitation is documented.
  - Diff review finds no raw secrets, raw prompts, raw transcripts, unsafe logs,
    or unrelated changes.
- **Validation**:
  - Prior Sprint focused tests.
  - `mix precommit`.

### Task 10.2: Run compact local browser QA

- **Location**:
  - `.qa/web`
  - widget frontend/admin surfaces
- **Description**: Run compact browser QA for widget progress, capability-gap
  path, admin turn page, prompt evidence, meters, and export access.
- **Dependencies**: Task 10.1.
- **Acceptance Criteria**:
  - No browser console errors.
  - No failed widget/admin requests.
  - Mobile and desktop widget states fit without overlap.
  - Admin meters and timelines render without exposing unsafe data.
- **Validation**:
  - Project browser QA command or token-efficient Playwright harness.

### Task 10.3: Deploy and run fresh staging widget QA

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - staging storefront widget
- **Description**: Deploy the validated release to staging and run fresh widget
  sessions from the frontend for invalid add-to-cart, product recommendation,
  store-policy question, long wait, cancel, and retry terminal states.
- **Dependencies**: Task 10.2.
- **Acceptance Criteria**:
  - Fresh sessions/turns are created from the real widget.
  - Invalid add-to-cart style flow returns LLM-authored current-capability
    limitation and helpful next step.
  - Failed-token share is lower than the June 9 reference failure.
  - Admin and export evidence explain the run without raw content exposure.
  - Rollback image is recorded.
- **Validation**:
  - Staging browser QA summary.
  - Safe export review.
  - Admin correlation notes.

### Sprint 10 Validation Note

Sprint 10 local validation passed on June 14, 2026:

- Focused Phase 53 ExUnit suite: `113 tests, 0 failures`.
- `npm --prefix assets run typecheck`: passed.
- `mix precommit`: `991 tests, 0 failures`.
- Local widget workflow QA: `6 passed`.
- Local fixture-backed admin baseline/evidence QA: `4 passed`.
- Staging release deployed healthy at
  `54286b443af3b7b5ac3890ed68dd5404c78bf6ff`; available rollback image on
  host includes `4b13f0dc87a0cb5420d04b27ef1793b09a6a1a98`.
- Post-deploy staging storefront shell smoke:
  `4 passed, 1 skipped`.

The fresh staging invalid add-to-cart QA did not satisfy the Sprint 10 success
criterion. Two fresh widget sessions were created from the real storefront:

- `chat_sess_qXJc8h-_5kq6kh8nN8C9iuui` /
  `chat_turn_IaQ0fG6rqOZnBpnIZv09HHOY`
- `chat_sess_jAEwRBoigiaz8YWeM6bYVcfm` /
  `chat_turn_GFFm9UZXAgMkGkGwI-EwJa-k`

Safe staging evidence shows the planner did identify
`capability_gap_category: mutable_commerce`, but the final-answer attempt then
failed with `failure_category: claim_grounding_failure`,
`terminal_reason: unsupported_grounding_claims`, and the widget rendered the
generic terminal retry state. This is materially better than the June 9
planner-retry loop because the planner gap is now explicit and only one
final-answer failure follows, but the product goal remains incomplete until the
capability-gap final-answer contract no longer gets rejected for explaining the
current limitation.

Follow-up Sprint 11 must fix the final-answer grounding contract/validator path
for capability-gap limitation prose and include a quality-agent review task
before rerunning the same live staging invalid-action QA.

## Sprint 11: Capability-Gap Final-Answer Validation Closure

**Goal**: Complete the Phase 53 invalid-action workflow by allowing
LLM-authored current-capability limitation prose to pass final-answer
validation without allowing fake cart, checkout, payment, order, or policy
facts.

**Review Finding**:

- Severity: High.
- Area: final-answer grounding validation after `capability_gap`.
- Evidence: Sprint 10 live staging sessions
  `chat_sess_qXJc8h-_5kq6kh8nN8C9iuui` and
  `chat_sess_jAEwRBoigiaz8YWeM6bYVcfm`.
- Cause: planner attempts correctly persisted
  `capability_gap_category: mutable_commerce`, but final-answer attempts failed
  `unsupported_grounding_claims` because safe limitation wording mentioning
  cart/payment terms is still classified as unsupported commerce action claims.

### Task 11.1: Pass capability-gap limitation prose safely

- **Location**:
  - `lib/chatbot_hub_ve/chat/answer_claims.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
- **Description**: Thread the planner capability-gap state into final-answer
  validation and allow only explicit limitation wording for current unsupported
  mutable commerce or store-policy capabilities.
- **Acceptance Criteria**:
  - `capability_gap` final-answer prose such as "no puedo agregar al carrito"
    passes when it clearly states a limitation.
  - Positive or completed-action claims such as "ya lo agregue", "checkout
    listo", or "pago procesado" still fail validation.
  - Price, stock, delivery, payment, warranty, and other grounded facts still
    require selected evidence.

### Task 11.2: Add workflow regression coverage

- **Location**:
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
- **Description**: Add focused tests for the staging-shaped capability-gap
  path where planner chooses `capability_gap`, final-answer LLM writes a safe
  limitation, and the turn completes without deterministic shopper-visible
  fallback.
- **Acceptance Criteria**:
  - Tests prove the answer remains LLM-authored.
  - Tests prove no unavailable tool call is attempted.
  - Tests prove unsafe positive mutation claims remain rejected.

### Task 11.3: Quality-agent gate and staging rerun

- **Location**:
  - local quality gates
  - staging widget/admin QA
- **Description**: Run focused tests, `mix precommit`, `mix quality.agent`, the
  compact widget QA, and the live invalid add-to-cart staging QA rerun.
- **Acceptance Criteria**:
  - Local gates pass or any limitation is documented.
  - The live staging invalid add-to-cart flow completes with LLM-authored safe
    limitation prose and no unavailable tool call.
  - Admin/export evidence shows the planner capability gap and successful
    final-answer recovery without raw prompts, raw transcripts, provider
    bodies, secrets, or hidden reasoning.

### Sprint 11 Validation Note

Sprint 11 closed the Sprint 10 live staging failure on June 14, 2026:

- Focused direct regression tests:
  `mix test test/chatbot_hub_ve/chat/recommendation_presentation_test.exs test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  passed with `34 tests, 0 failures`.
- Broader Phase 53 focused suite passed with `140 tests, 0 failures`.
- `npm --prefix assets run typecheck`: passed.
- `mix precommit`: passed with `993 tests, 0 failures`.
- Local compact widget QA: `6 passed`.
- `mix quality.agent`: passed size, dependency audit, Sobelow, Credo, and
  Doctor; Dialyzer still failed on 13 pre-existing baseline warnings outside
  the Sprint 11 change.
- Staging deployed clean release
  `e4d4b26ee960c44663329e5a055d3a02020e9617`.
- Fresh live storefront invalid add-to-cart session
  `chat_sess_m7kFHMWWvWmg5duJqoLyjsPX` completed successfully with turn
  `chat_turn_favVUGyr_mmhwX6nXXXVma0R`.
- Safe staging evidence: planner attempt `41` succeeded with
  `capability_gap_category: mutable_commerce`; final-answer attempt `42`
  succeeded; no unavailable tool call was recorded.
- Admin/export correlation against the completed session passed:
  `1 passed`, with `adminErrorCount: 0`, `requestFailureCount: 0`, and
  `failedResponseCount: 0`.

## Sprint 12: Dialyzer Baseline Cleanup And Phase Closure

**Goal**: Close the remaining Phase 53 quality-agent Dialyzer baseline without
changing assistant behavior, widget contracts, tenant boundaries, prompt
preview security, or export semantics.

**Review Finding**:

- Severity: Medium.
- Area: static analysis / quality gate.
- Evidence: Sprint 11 `mix quality.agent` passed size, dependency audit,
  Sobelow, Credo, and Doctor, but Dialyzer still reported 13 baseline warnings.
- Cause: Dialyzer narrowed module-attribute `MapSet` literals, struct-like
  admin/export maps, and already-covered function clauses more aggressively
  than the source intended.

### Task 12.1: Fix opaque MapSet membership warnings

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/prompt_preview.ex`
  - `lib/chatbot_hub_ve/chat/prompt_layer_registry.ex`
- **Description**: Replace constant `MapSet` module attributes used only for
  membership checks with list membership or another Dialyzer-friendly constant
  form.
- **Acceptance Criteria**:
  - Prompt preview availability and deterministic-preview behavior remain the
    same.
  - No prompt content, raw provider body, hidden reasoning, transcript,
    credential, or token is exposed.

### Task 12.2: Remove impossible branches and unreachable clauses

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations/prompt_preview.ex`
  - `lib/chatbot_hub_ve/admin_operations/sanitized_export.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - `lib/chatbot_hub_ve_web/components/admin_components.ex`
- **Description**: Remove or narrow branches Dialyzer proves unreachable while
  preserving public behavior and safe fallback behavior where the caller can
  still pass unknown data.
- **Acceptance Criteria**:
  - No behavior-changing shortcut, warning ignore, or widened `any()` escape is
    added.
  - Admin prompt preview and export safety remain allowlisted and bounded.

### Task 12.3: Quality-agent validation, staging deploy, and archive

- **Location**:
  - local quality gates
  - staging deployment
  - `docs/archive`
- **Description**: Run focused checks, `mix precommit`, and
  `mix quality.agent`; deploy the passing release to staging; verify health;
  mark Phase 53 complete and archive the plan.
- **Acceptance Criteria**:
  - `mix quality.dialyzer` passes.
  - `mix quality.agent` passes.
  - Staging `/up` is healthy after deploy.
  - Phase 53 plan is moved to `docs/archive/` with completed status.

### Sprint 12 Local Validation Note

Sprint 12 local quality cleanup passed on June 14, 2026:

- Focused compile gate: `mix compile --warnings-as-errors` passed.
- Focused regression tests for prompt preview, sanitized export, planner phase,
  and turn lifecycle passed with `17 tests, 0 failures`.
- `mix quality.dialyzer`: passed with `Total errors: 0`.
- `mix precommit`: passed with `993 tests, 0 failures`.
- `mix quality.agent`: passed all six checks: size, dependency audit, Sobelow,
  Credo, Dialyzer, and Doctor.

### Sprint 12 Staging Validation Note

Sprint 12 deployed to staging on June 14, 2026:

- Staging release:
  `f5a61600a6ad2c3a25da16ff2db9917fc9b64114`.
- Kamal reported the deployed web container healthy.
- Staging health endpoint returned `{"status":"ok","app":"chatbot_hub_ve"}`.
- Compact staging widget smoke passed with `4 passed, 1 skipped`.

## Testing Strategy

- Use focused ExUnit tests per Sprint before broader checks.
- Preserve existing Mox/fake-provider tests for deterministic local coverage.
- Add tests for tenant scoping, safe metadata, prompt-manifest reconciliation,
  retry decisions, and no raw text leakage in failure metadata.
- Use `mix precommit` at phase handoff.
- Use compact browser QA for widget/admin changes.
- Run fresh staging widget QA only after local checks pass.

## Potential Risks & Gotchas

- **Risk: deterministic answer creep.** Mitigation: tests must prove
  capability-gap visible prose comes from final-answer LLM response, not backend
  string templates.
- **Risk: over-restricting future commerce features.** Mitigation: capability
  manifest describes current runtime availability and contract version, not
  permanent impossibility.
- **Risk: retry policy becomes too strict.** Mitigation: keep malformed,
  missing, blank, and truncated structured outputs retryable; only stop/reroute
  failures where retry cannot add evidence or capability.
- **Risk: capability manifest becomes another static prompt blob.** Mitigation:
  generate from tool/runtime config and keep it compact, versioned, and audited.
- **Risk: admin meters conflate context and spend.** Mitigation: render
  separate context-window and provider-spend meters with separate data sources.
- **Risk: final-answer recovery adds one extra provider call.** Mitigation:
  compare against removed planner retries; the path should be cheaper than
  repeated planner attempts and should complete with a better UX.
- **Risk: old compacted summaries mention stale actions.** Mitigation:
  reference-only semantics and current capability manifest must override stale
  summary context.

## Rollback Plan

- Each Sprint is committed separately and can be reverted independently.
- Capability manifest prompt layer can be disabled by removing it from prompt
  assembly while preserving schema/data changes.
- Planner `capability_gap` routing can fall back to existing
  `final_answer`/`needs_clarification` handling if a provider route rejects the
  expanded schema.
- Retry policy changes can be reverted to the prior bounded same-route and
  ordered-route fallback behavior.
- Widget progress additions are backward-compatible SSE/UI enhancements; older
  event handling remains valid if new labels are removed.
- Admin meters/timeline/export additions are read-only and can be hidden without
  changing core workflow behavior.
