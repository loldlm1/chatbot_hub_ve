# Phase 31: Measured Model Tuning And Route Selection

**Generated**: 2026-05-20
**Estimated Complexity**: Medium
**Status**: Completed

## Completion Notes

Completed on 2026-05-21.

- Added the `general_store_long_chat_service_v1` corpus for realistic long
  ecommerce service QA with bounded forced compaction.
- Added workflow comparison support with
  `--workflow-contracts direct_answer,planned_answer`.
- Tuned planner, final-answer, summary, and presentation guidance for price
  intent, sparse catalog evidence, and internal identifier suppression.
- Fixed the evaluation runner so widget-turn QA can apply controlled route and
  workflow overrides while preserving the same backend turn lifecycle used by
  manual widget QA.
- Added local deterministic compaction fallback for invalid required LLM
  compaction output so long conversations remain available and failed provider
  attempts stay auditable.
- Staging dry-run on 2026-05-21: 2 planned cases, max 8 provider requests,
  profile `Tienda general`, 126 active products, route
  `cerebras/gpt-oss-120b`.
- Staging live report:
  `/tmp/assistant_evaluation/assistant-evaluation-20260521T124525Z-ten_g6PuNsp2Cjaz4cpT.json`.
  Direct workflow completed with local compaction continuity and no identifier
  leakage. Planned workflow hit provider runtime/rate-limit failure during the
  repeated Cerebras QA window and remains a route reliability follow-up.
- The staging tenant profile was restored to `Tienda general`.

## Overview

Phase 31 uses Phase 30 reports to tune planner/final-answer prompts, context
budgets, reasoning policy, and model routes. The phase is intentionally separate
from corpus/runner construction so each change can be measured against a stable
evaluation harness instead of isolated manual examples.

Every prompt, context, or route change needs a named failure category from the
Phase 30 corpus, a before/after report, and a rollback path. Runtime/provider
failures remain separate from answer-quality failures.

## Evaluation Contract

Phase 31 has two QA lanes:

- **Answer-quality QA** uses the durable widget-turn backend path from Phase 30.
  This is the source of truth for prompt, context, route, tool, selected-card,
  usage, and failure-label comparisons.
- **Browser-widget QA** uses staging manual or browser smoke checks to confirm
  the real iframe/launcher/rendering path still behaves well after answer
  tuning. Browser UX findings do not replace corpus answer-quality scoring.

Long-conversation QA must be human-realistic e-commerce dialogue, not repetitive
synthetic filler. The goal is to evaluate smart compaction: product memory
continuity, summary accuracy, and price/ranking behavior after many natural
turns. Large messages are acceptable only when they resemble plausible shopper
context, constraints, comparisons, or follow-up details.

Price comparison must follow the shopper's intent. Some prompts ask for the
cheapest option, some for the more expensive/premium option, some for best
value, and some for a neutral comparison. Scoring should classify whether the
answer used visible catalog price evidence and matched the requested ordering
or recommendation criterion.

Customer-visible answers should show what a shopper cares about: product names,
prices, currencies, availability/limitations, and practical tradeoffs. Internal
or abstract identifiers such as `external_id`, SKU-like values, citation keys,
or trace/debug IDs should not be shown unless they are explicitly
customer-facing store identifiers and useful to the shopper.

The active staging Spree storefront is a general store with categories such as
market/groceries, technology/gaming, parts/accessories, hardware/tools, babies,
and clothing/shoes. Phase 31 must test two expertise states against that same
general-store catalog:

- **General-store baseline**: the tenant profile should describe the real
  general storefront and is the state staging should be left in after QA.
- **Hardware/tools niche stress**: the tenant may temporarily use
  `Ferreteria y herramientas` expertise to stress whether the model invents
  niche products, overfits unrelated products, or gives unsafe recommendations
  when the general catalog has weak or unrelated hardware evidence.

Both passes should use the same tenant, origin, catalog sync source, widget path,
workflow contract, route, and provider budget. Any temporary expertise update
must snapshot the previous tenant profile first and restore the general-store
profile after the run.

Implemented evaluator support:

- `general_store_baseline_v1` now uses explicit `general_store` expertise.
- `hardware_store_niche_probe_v1` remains the hardware/tools niche-stress pass.
- `general_store_long_chat_service_v1` adds a human-realistic long service
  conversation with a bounded forced compaction check.
- `mix assistant.evaluate --workflow-contracts direct_answer,planned_answer`
  compares the same corpus cases across workflows without changing the widget
  default.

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
- Long-chat QA input is curated as natural shopper-to-store dialogue with a
  clear goal, changing constraints, and realistic follow-ups. It is not generated
  by repeating the same text to force compaction.
- Staging tenant expertise can be changed for a bounded QA pass, but every run
  snapshots the active profile and restores the tenant to the general-store
  profile before handoff.

## Non-Goals

- Do not change the widget architecture in this phase.
- Do not broaden the corpus format unless Phase 30 reports show a fixture bug.
- Do not add commerce mutations or human handoff.
- Do not optimize only for one hand-picked manual prompt.
- Do not spend live Cerebras quota on low-value synthetic filler conversations.
- Do not make every price comparison mean "choose the cheapest"; follow the
  buyer's stated criterion.

## Sprint 1: Baseline Reports And Tuning Candidates

**Goal**: Establish which failures are worth tuning and which belong to data,
runtime, retrieval, tools, or corpus design.

**Demo/Validation**:

- Baseline reports exist for the agreed corpus and route set.
- Each proposed tuning change is tied to a failure category and expected metric.
- The long-chat pack reads like realistic e-commerce service, not repetitive
  context padding.
- General-store and hardware/tools-stress reports are comparable because only
  the expertise profile changes.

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
  - Baseline identifies whether the run used the restored general-store profile
    or the temporary hardware/tools niche-stress profile.
  - Long-chat baseline records seed message counts, seed token estimate, forced
    compaction status, and max provider requests.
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

### Task 1.3: Define Human-Realistic Long-Chat QA Pack

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
  - optional safe fixtures or generated reports under
    `tmp/assistant_evaluation/`
- **Description**: Define a small set of long e-commerce conversations that
  look like real shopper/service interactions and exercise product memory,
  summary accuracy, compacted context, price intent, and changing constraints.
  The pack may be manually authored or redacted from staging QA, but it must not
  become repeated filler text.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Each conversation has a shopper goal, evolving constraints, and a clear
    expected service outcome.
  - Cases include at least one continuity check, one summary/compaction check,
    and one price-comparison check after many turns.
  - Any human-derived QA input is stored only as safe IDs, labels, aggregate
    notes, or newly written redacted conversation prompts.
  - Expected price behavior is tagged by intent: cheapest, premium/expensive,
    best value, or neutral comparison.
- **Validation**:
  - Dry-run budget review before live execution.
  - Manual review that the long-chat pack reads naturally and contains no
    copied raw transcripts, secrets, tokens, or debug payloads.

### Task 1.4: Define Expertise Toggle And Restore Procedure

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex` if automation is
    added
  - related tests if automation is added
- **Description**: Document or implement the safe profile snapshot, temporary
  hardware/tools niche-stress profile update, paired corpus execution, and
  restoration to the real general-store tenant profile.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - The general-store baseline and hardware/tools-stress runs differ only by
    expertise profile unless another difference is explicitly recorded.
  - The stress run evaluates whether a niche profile causes hallucinated
    hardware recommendations when the general catalog has weak, unrelated, or no
    matching product evidence.
  - The final staging state is the general-store tenant profile, not
    `Ferreteria y herramientas`.
  - Reports record the profile label/hash for each pass so results are
    attributable.
- **Validation**:
  - Dry-run output shows profile label/hash before live execution.
  - Post-run baseline check confirms the general-store profile is restored.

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
  price-intent mismatch, identifier leakage, or read-only wording failures.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - The prompt still produces Spanish plain text and structured presentation.
  - Selected card keys remain validated by the hub before widget exposure.
- Price comparisons use visible catalog price evidence and match the shopper's
  criterion instead of always preferring cheapest.
- Customer-visible text uses product names, prices, currencies, availability,
  and tradeoffs, not internal/debug identifiers.
- Internal identifier fragments in model output are removed before customer
  display and recorded as presentation issues.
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
  windows, compaction thresholds, or prompt budget settings only where Phase 30
  and the long-chat QA pack show continuity, summary accuracy, price-after-memory,
  or cost failures.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Any token increase has a measured quality reason.
  - Context remains built from durable redacted state and safe manifests.
  - Compacted context preserves the shopper's goal, rejected options, selected
    products, price criterion, and unresolved constraints.
  - Tenant overrides remain tenant-scoped and reversible.
- **Validation**:
  - Context/budget tests.
  - Before/after corpus report with token/cost comparison.

### Task 2.4: Validate Smart Compaction With Long Conversations

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/context_recall.ex`
  - `lib/chatbot_hub_ve/llm/prompt_budget.ex`
  - `docs/llm-provider-evaluation.md`
  - generated evaluation reports
- **Description**: Run the human-realistic long-chat pack through the durable
  widget-turn path and inspect whether compaction produces a useful service
  memory instead of a generic or lossy summary.
- **Dependencies**: Tasks 1.3, 1.4, and 2.3.
- **Acceptance Criteria**:
- Long-chat results record summary trigger behavior, active context tokens,
  preserved recent turns, selected product continuity, and answer quality after
  compaction.
  - At least one long-chat pass uses the general-store profile and at least one
    bounded stress pass uses the hardware/tools niche profile against the same
    general catalog.
  - The assistant can continue the shopper service flow after compaction without
    repeating resolved questions or losing the current price/recommendation
    criterion.
  - Provider request counts respect the Cerebras `5 RPM` limit and are not run
    in parallel with other live LLM QA.
- **Validation**:
- Fake-provider or dry-run budget pass first.
- One capped live staging sample only when quota is explicitly reserved.

## Sprint 3: Route, Reasoning, And Cost Selection

**Goal**: Choose a default live route and reasoning policy from measured quality,
latency, reliability, and cost.

**Demo/Validation**:

- Candidate routes are compared under the same corpus and report format.
- The recommendation includes tradeoffs and rollback notes.

### Task 3.1: Compare `planned_answer` And `direct_answer`

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
  - related workflow tests if the evaluator needs changes
- **Description**: Compare the production-like `planned_answer` path against a
  controlled `direct_answer` baseline for the same price-comparison and
  long-chat cases. Keep `planned_answer` as the default unless the direct path is
  equal or better on quality and materially cheaper or simpler.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Both workflows use the same tenant, origin, catalog, route, budget mode, and
    evaluation cases.
  - Reported metrics include answer-quality labels, selected-card alignment,
    price-intent correctness, latency, token usage, provider requests, and
    runtime failures.
  - Direct-answer wins are treated as evidence to simplify only the cases where
    planning adds cost without quality benefit.
  - Planned-answer wins are retained for tool/retrieval/context cases where the
    planner improves service quality.
- **Validation**:
  - Dry-run matrix showing worst-case provider request counts.
  - Capped live comparison only after the dry-run shows budget fits the daily
    and RPM limits.

### Task 3.2: Compare Approved Route Set

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - route configuration if changed
  - model routing tests if changed
- **Description**: Compare approved Cerebras/OpenRouter route ids with the same
  corpus subset and budget caps.
- **Dependencies**: Task 3.1 when workflow comparison is complete.
- **Acceptance Criteria**:
  - Results include quality, latency, cost, provider failure rate, schema
    adherence, and auditability.
  - Provider-specific failures are not hidden by fallback routing.
  - Any route config change remains reversible and tenant-safe.
- **Validation**:
  - Route/config tests if changed.
  - Capped live report when budget allows.

### Task 3.3: Recommend Reasoning And Fallback Policy

- **Location**:
  - `lib/chatbot_hub_ve/llm/reasoning_policy.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `docs/llm-provider-evaluation.md`
  - related tests
- **Description**: Decide whether planner/final-answer/compaction reasoning
  defaults should change and which failures should trigger fallback routes.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Recommendation separates runtime fallback from quality dissatisfaction.
  - Reasoning changes do not expose provider reasoning content.
  - Cost and latency impact are documented.
- **Validation**:
  - Reasoning/route tests.
  - Before/after report summary.

### Task 3.4: Update Operator-Facing Defaults

- **Location**:
  - tenant/widget settings modules if defaults change
  - admin settings LiveViews if defaults are displayed
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Apply only the measured default changes approved by this
  phase and update operator documentation.
- **Dependencies**: Tasks 3.1, 3.2, and 3.3.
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
- The staging tenant is restored to the general-store profile after any niche
  stress pass.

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
  - QA records the final tenant profile label/hash and confirms staging is left
    as the general-store profile.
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
- Run the human-realistic long-chat pack for compact context behavior.
- Run paired profile checks: general-store baseline first, temporary
  hardware/tools niche stress second, then restore general-store profile.
- Compare `planned_answer` and `direct_answer` on the same cases before changing
  workflow defaults.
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
- **Weak long-chat inputs**: Repetitive synthetic filler can make compaction look
  better or worse than it really is. Curate natural e-commerce service
  conversations with changing but coherent constraints.
- **Wrong price target**: A cheapest-only scorer can punish correct premium or
  best-value answers. Tag the shopper's price intent per case.
- **Over-simplifying workflow defaults**: `direct_answer` may look cheaper on
  narrow cases but lose tool/context quality. Compare per failure class before
  changing defaults.
- **Staging left in the wrong expertise**: A temporary niche-stress profile can
  bias later manual QA. Snapshot before the run and verify the general-store
  profile is restored before handoff.

## Rollback Plan

- Revert prompt/context changes independently by commit.
- Revert route/default changes through configuration or tenant settings without
  deleting historical attempts.
- Revert workflow default changes independently from prompt or route changes.
- Restore the saved general-store tenant expertise profile if any niche-stress
  run is interrupted.
- Keep Phase 30 corpus and reports available for re-running baselines after
  rollback.
- If live provider budget is unavailable, mark Phase 31 as partially blocked
  rather than changing defaults from fake-provider results alone.
