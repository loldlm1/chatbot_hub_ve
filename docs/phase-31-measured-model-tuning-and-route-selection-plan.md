# Phase 31: Measured Model Tuning And Route Selection

**Generated**: 2026-05-20
**Estimated Complexity**: Medium
**Status**: Planned

## Overview

Phase 31 uses Phase 30 reports to tune planner/final-answer prompts, context
budgets, reasoning policy, and model routes. The phase is intentionally separate
from corpus/runner construction so each change can be measured against a stable
evaluation harness instead of isolated manual examples.

Every prompt, context, or route change needs a named failure category from the
Phase 30 corpus, a before/after report, and a rollback path. Runtime/provider
failures remain separate from answer-quality failures.

## Phase 30 Baseline Input

The first paired live staging corpus run completed on 2026-05-21 with the
active staging tenant profile `Ferreteria y herramientas`, workflow
`planned_answer`, and route `cerebras/gpt-oss-120b`.

- Report path in the staging container:
  `/tmp/assistant_evaluation/assistant-evaluation-20260521T022034Z-ten_g6PuNsp2Cjaz4cpT.json`
- Completed cases: 6.
- Runtime failed cases: 0.
- Failure labels: `price_comparison_missing` occurred twice.
- Identifier leakage: passed in all measured cases.
- Product existence accuracy: passed in all measured cases.
- Prompt-context review flags: none.
- Usage: 35,673 input tokens and 2,650 output tokens.

Phase 31 should start with the two measured price-comparison failures before
changing broader prompt, route, or reasoning defaults. The baseline did not
reproduce customer-visible `external_id` leakage or invented-product failures,
so those remain watchlist labels rather than first tuning targets.

## Prerequisites

- Phase 30 is complete.
- At least one fake-provider corpus run succeeds end to end.
- At least one bounded live-provider sample exists when provider budget allows,
  or the lack of budget is explicitly documented.
- Reports link failures to safe prompt manifests, workflow steps, tool results,
  selected cards, token/cost usage, and runtime diagnostics.
- No raw prompts, full transcripts, raw provider payloads, keys, tokens, hidden
  reasoning, or unsafe QA artifacts are used for tuning notes.

## Non-Goals

- Do not change the widget architecture in this phase.
- Do not broaden the corpus format unless Phase 30 reports show a fixture bug.
- Do not add commerce mutations or human handoff.
- Do not optimize only for one hand-picked manual prompt.

## Sprint 1: Baseline Reports And Tuning Candidates

**Goal**: Establish which failures are worth tuning and which belong to data,
runtime, retrieval, tools, or corpus design.

**Demo/Validation**:

- Baseline reports exist for the agreed corpus and route set.
- Each proposed tuning change is tied to a failure category and expected metric.

### Task 1.1: Capture Baseline Corpus Results

- **Location**:
  - `tmp/assistant_evaluation/` reports
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Run the Phase 30 corpus in fake-provider mode and, when
  budget allows, a capped live-provider sample for approved Cerebras/OpenRouter
  routes.
- **Dependencies**: Phase 30.
- **Acceptance Criteria**:
  - Baseline includes quality score summaries, latency, cost, provider failure
    rate, card alignment, route metadata, and prompt budget mode.
  - Live results are clearly separated from fake-provider results.
  - Runtime failures are excluded from answer-quality pass/fail counts.
- **Validation**:
  - Baseline report review.
  - No unsafe report content.

### Task 1.2: Prioritize Tuning Candidates

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - optional tuning notes under `docs/deployment/staging-runbook.md`
- **Description**: Map the highest-impact failures to candidate changes:
  planner wording, final-answer wording, tenant expertise placement, retrieval
  policy, context recall, compaction budget, reasoning level, or route order.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Each candidate names the Phase 30 failure label it addresses.
  - Each candidate names the metric expected to improve.
  - Candidates that belong to catalog data or widget/runtime are deferred out of
    this phase instead of patched as prompt changes.
- **Validation**:
  - Documentation review against the report.

## Sprint 2: Prompt And Context Budget Tuning

**Goal**: Improve answer quality with small measured changes to prompt/context
construction.

**Demo/Validation**:

- Each prompt/context change has a before/after corpus result.
- Prompt token growth is bounded and recorded.
- Global safety and read-only rules stay server-owned.

### Task 2.1: Tune Planner Prompt From Measured Failures

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
- **Description**: Adjust planner wording only where Phase 30 shows repeated
  query-rewrite, tool-selection, stale-context, or clarification failures.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - The change has a named failure category and expected score improvement.
  - Planner prompt size remains within budget.
  - Planner output schema and server-side tool contract remain unchanged.
- **Validation**:
  - Focused prompt/planner tests.
  - Before/after corpus report.

### Task 2.2: Tune Final-Answer Prompt And Card Alignment

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
  - relevant prompt tests
- **Description**: Adjust final-answer instructions only where Phase 30 shows
  groundedness, card/text mismatch, no-match fallback, repeated recommendation,
  or read-only wording failures.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - The prompt still produces Spanish plain text and structured presentation.
  - Selected card keys remain validated by the hub before widget exposure.
  - No cart/checkout/order/support mutation language is introduced.
- **Validation**:
  - Focused prompt and presentation tests.
  - Before/after corpus report.

### Task 2.3: Tune Context Budgets And Recall Policy

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/context_recall.ex`
  - `lib/chatbot_hub_ve/llm/prompt_budget.ex`
  - related context and budget tests
- **Description**: Adjust bounded context recall, summary placement, recent-turn
  windows, or prompt budget settings only where Phase 30 shows continuity or
  cost failures.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Any token increase has a measured quality reason.
  - Context remains built from durable redacted state and safe manifests.
  - Tenant overrides remain tenant-scoped and reversible.
- **Validation**:
  - Context/budget tests.
  - Before/after corpus report with token/cost comparison.

## Sprint 3: Route, Reasoning, And Cost Selection

**Goal**: Choose a default live route and reasoning policy from measured quality,
latency, reliability, and cost.

**Demo/Validation**:

- Candidate routes are compared under the same corpus and report format.
- The recommendation includes tradeoffs and rollback notes.

### Task 3.1: Compare Approved Route Set

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - route configuration if changed
  - model routing tests if changed
- **Description**: Compare approved Cerebras/OpenRouter route ids with the same
  corpus subset and budget caps.
- **Dependencies**: Sprint 2 when prompt/context changes are complete.
- **Acceptance Criteria**:
  - Results include quality, latency, cost, provider failure rate, schema
    adherence, and auditability.
  - Provider-specific failures are not hidden by fallback routing.
  - Any route config change remains reversible and tenant-safe.
- **Validation**:
  - Route/config tests if changed.
  - Capped live report when budget allows.

### Task 3.2: Recommend Reasoning And Fallback Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/reasoning_policy.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `docs/llm-provider-evaluation.md`
  - related tests
- **Description**: Decide whether planner/final-answer/compaction reasoning
  defaults should change and which failures should trigger fallback routes.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Recommendation separates runtime fallback from quality dissatisfaction.
  - Reasoning changes do not expose provider reasoning content.
  - Cost and latency impact are documented.
- **Validation**:
  - Reasoning/route tests.
  - Before/after report summary.

### Task 3.3: Update Operator-Facing Defaults

- **Location**:
  - tenant/widget settings modules if defaults change
  - admin settings LiveViews if defaults are displayed
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Apply only the measured default changes approved by this
  phase and update operator documentation.
- **Dependencies**: Tasks 3.1 and 3.2.
- **Acceptance Criteria**:
  - Existing tenant settings are not silently overwritten unless explicitly
    planned.
  - Defaults are documented with the baseline they replaced.
  - Rollback path is clear.
- **Validation**:
  - Focused config/admin tests if code changes.

## Sprint 4: Staging Signoff And Roadmap Handoff

**Goal**: Prove measured tuning improved or clarified production defaults and
leave the next roadmap boundary explicit.

**Demo/Validation**:

- One bounded staging sample confirms the selected defaults through the real
  widget-turn path.
- The roadmap records what remains out of scope.

### Task 4.1: Run Bounded Staging Confirmation

- **Location**:
  - staging runbook
  - generated evaluation reports
- **Description**: Run a small live corpus sample with explicit provider budget
  and inspect the highest-risk failures through admin audit.
- **Dependencies**: Sprints 2-3.
- **Acceptance Criteria**:
  - QA records pass/fail counts, failure categories, aggregate token/cost, route
    metadata, and selected defaults.
  - Provider/runtime failures remain distinct from answer-quality failures.
  - No unsafe artifacts are retained.
- **Validation**:
  - Bounded live widget-turn QA when provider budget allows.

### Task 4.2: Update Roadmap And Provider Evaluation Docs

- **Location**:
  - `docs/next-integration-roadmap.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Capture selected route defaults, reasoning policy, prompt
  changes, context budget changes, remaining corpus gaps, and suggested next
  phase boundary.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Roadmap records Phase 31 completion criteria.
  - Provider evaluation doc records the measured recommendation.
  - Any deferred work is assigned to a future phase instead of hidden in notes.
- **Validation**:
  - Documentation review.

## Testing Strategy

- Run focused prompt/context/route tests for each changed module.
- Run fake-provider corpus before live-provider confirmation.
- Run capped live-provider samples only when provider budget is explicitly
  available.
- Record before/after aggregate metrics for every tuning change.
- Run `mix precommit` before completion unless the environment cannot support it.

## Potential Risks And Gotchas

- **Overfitting the corpus**: Tune from repeated failure categories, not single
  isolated examples.
- **Prompt bloat**: Record token impact and reject changes whose cost increase
  is not justified by measured quality.
- **Runtime failures look like quality failures**: Keep Phase 30 failure labels
  intact and exclude provider/widget runtime failures from prompt conclusions.
- **Route fallback hides provider defects**: Compare primary route failures
  explicitly before fallback behavior.
- **Unsafe QA notes**: Use report ids and aggregate metrics, not copied prompts
  or transcripts.

## Rollback Plan

- Revert prompt/context changes independently by commit.
- Revert route/default changes through configuration or tenant settings without
  deleting historical attempts.
- Keep Phase 30 corpus and reports available for re-running baselines after
  rollback.
- If live provider budget is unavailable, mark Phase 31 as partially blocked
  rather than changing defaults from fake-provider results alone.
