# Plan: Phase 24 LLM Economics, Pricing Scenarios, And Deterministic Turn Cleanup

**Generated**: 2026-05-17
**Estimated Complexity**: High
**Status**: In Progress

## Overview

Phase 24 turns the rough Phase 23 economics report into an operator-grade
pricing workspace while finishing the runtime cleanup left behind by the
compaction redesign.

The phase has two related goals:

1. Give operators a real economics calculator that starts from observed average
   completed-turn usage, lets every important assumption be edited, and answers
   the commercial question: “How many total messages can we safely offer at this
   price and desired benefit?”
2. Remove the remaining ambiguity from Phase 23 by making compaction purely
   deterministic in-turn behavior and exposing its contract beside the other
   effective prompts in admin.

The core accounting decision is:

- Historical attempts keep an immutable attempt-time cost snapshot for audit.
- Calculator scenarios are dynamic what-if projections.
- Future attempt snapshots use the active pricing assumptions at write time, but
  changing a scenario later must not rewrite old usage history.

## Prerequisites

- Phase 23 completed and archived.
- Existing tenant activity, chat/session audit, attempt usage, stored token
  counts, prompt-budget modes, and `Usage.message_economics/2` reporting are
  available.
- Existing historical `estimated_cost_micros` fields remain the baseline audit
  source until any additive pricing-snapshot migration is introduced.
- Tenant/admin token and secrecy rules remain unchanged. Pricing screens must
  not expose provider credentials, raw prompts, or raw customer text.

## Settled Decisions

- The calculator is a stateless workspace, but it may load and save reusable
  pricing scenarios.
- Saved pricing scenarios are global hub-level presets first, not tenant-local
  presets.
- Active pricing is selected per `provider + model`, not through one global
  default that would blur materially different route costs.
- Saved pricing scenarios update in place for now rather than creating a
  versioned history.
- Default calculator values come from **all chat IDs and completed customer
  turns**, using the total average tokens actually consumed by the whole turn,
  including retries and compaction overhead.
- The calculator keeps the math intentionally simple at first:
  - if a completed visible turn spent about `5k` total tokens across
    `planned -> answer`, that turn contributes `5k`;
  - if another completed visible turn spent about `10k` total tokens across
    `compaction -> planner -> answer`, that turn contributes `10k`.
- Every important calculator field is editable.
- “Margin benefit %” means desired gain over provider cost. Example: `$100`
  expected provider cost with `50%` margin benefit yields a `$150` proposed sell
  price and `$50` expected benefit.
- Tier outputs should use the clearer label `total messages`, not `allowance`.
- Historical cost remains persisted for audit, but new rows are written from the
  then-active `provider + model` pricing assumptions rather than from fixed
  hardcoded defaults.
- Background `ChatCompactionWorker` runtime behavior is removed. If required
  compaction fails, the public retry flow causes the next turn attempt to run
  the same deterministic compaction contract again.
- The compaction system prompt appears first in tenant admin `Effective prompt
  preview`, above planner and final-answer contracts.

## Sprint 1: Deterministic Turn Cleanup And Prompt Audit

**Goal**: Finish the Phase 23 runtime contract so compaction has one canonical
live path and one visible prompt contract.

**Demo/Validation**:
- Trigger a turn that requires compaction.
- Confirm workflow audit shows in-turn compaction before planner/answer.
- Confirm no runtime path enqueues background compaction work.
- Open tenant admin and see the compaction contract as the first prompt-preview
  dropdown.

### Task 1.1: Remove background compaction runtime path
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve/workers/chat_compaction_worker.ex`,
  tests under `test/chatbot_hub_ve/`.
- **Description**: Remove automatic background maintenance/pre-warming for
  compaction so the live turn workflow is the only normal production path.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - No normal widget/chat path enqueues scheduled compaction jobs.
  - Required compaction remains blocking and deterministic inside the turn.
  - A failed required compaction surfaces a retryable public-safe error; a later
    client retry re-runs compaction naturally.
  - Legacy worker/job artifacts are removed or clearly deactivated if migration
    compatibility requires them to remain temporarily.
- **Validation**:
  - Focused chat-response tests for threshold, required, failed, and retry cases.
  - Oban/runtime tests proving no automatic compaction enqueue remains.

### Task 1.2: Add compaction contract to Effective prompt preview
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`,
  `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`,
  LiveView tests.
- **Description**: Expose the stable compaction system prompt in tenant admin as
  the first prompt-preview section, ahead of planner and final-answer sections.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Preview order is:
    1. compaction contract
    2. planner contract
    3. planner tenant context
    4. final-answer contract
    5. final-answer tenant expertise
  - Prompt text is still safe, stable, and tenant-aware where intended.
- **Validation**:
  - Prompt-builder tests and LiveView render tests.

### Task 1.3: Refresh Phase 23/24 operator docs
- **Location**:
  `docs/architecture.md`,
  `docs/deployment/staging-runbook.md`,
  `docs/next-integration-roadmap.md`.
- **Description**: Document the runtime change from pre-warming-plus-turn
  fallback to deterministic turn-local compaction only.
- **Dependencies**: Tasks 1.1-1.2.
- **Acceptance Criteria**:
  - Docs state that retries are client-triggered and re-run the same turn-local
    compaction flow.
  - No doc still presents background compaction as the normal runtime path.
- **Validation**:
  - Documentation review against current code.

## Sprint 2: Pricing Assumptions And Historical Cost Semantics

**Goal**: Separate immutable historical audit cost from dynamic calculator
scenarios without losing practical future pricing control.

**Demo/Validation**:
- Store an attempt under one pricing assumption set.
- Change the active pricing assumption.
- Show that old attempt history remains stable while a new attempt uses the new
  assumption for its stored snapshot.

### Task 2.1: Define global pricing scenarios and active route pricing
- **Location**:
  `lib/chatbot_hub_ve/usage/`,
  `lib/chatbot_hub_ve/llm/`,
  migrations if additive persistence is needed,
  tests.
- **Description**: Add the domain model for reusable global pricing scenarios
  and active pricing selection per `provider + model` used when new historical
  attempt-cost snapshots are written.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Global pricing scenarios can express provider/model label, input price per
    million, output price per million, currency, and margin defaults.
  - Active write-time pricing resolves by `provider + model`.
  - Scenario edits update the existing preset in place.
  - Historical attempts remain readable even if scenarios are edited later.
- **Validation**:
  - DataCase tests for scenario CRUD, active selection by `provider + model`,
    admin authorization, and historical stability.

### Task 2.2: Move future stored attempt-cost writes off hardcoded pricing
- **Location**:
  `lib/chatbot_hub_ve/llm/providers/*`,
  `lib/chatbot_hub_ve/usage.ex`,
  related tests.
- **Description**: Replace fixed cost constants as the only write-time source
  with the active pricing basis selected by the app.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - New attempts persist cost snapshots from active pricing assumptions matched
    by `provider + model`.
  - Existing historical rows are not retroactively rewritten.
  - Provider-specific actual cost, if available later, can coexist with the
    configured estimate without schema confusion.
- **Validation**:
  - Provider and usage tests with pricing changes across attempts.

### Task 2.3: Make cost semantics explicit in admin and docs
- **Location**:
  `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`,
  tenant admin LiveViews,
  `docs/architecture.md`,
  `docs/security.md`.
- **Description**: Rename/help-text the admin cost views so operators can tell
  historical stored cost apart from calculator scenario cost.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Historical audit cost never looks like live what-if pricing.
  - UI text explains which numbers are stored history and which are scenario
    outputs.
- **Validation**:
  - LiveView tests and documentation review.

## Sprint 3: Operator Economics Calculator

**Goal**: Build the actual admin calculator used to design commercial message
limits and pricing.

**Demo/Validation**:
- Open the calculator from tenant admin.
- See observed completed-turn averages prefilled.
- Change input/output prices, total messages, and margin-benefit percentage.
- Save/load a pricing scenario.
- Instantly see expected total cost, sell price, benefit, and tier total-message
  suggestions.

### Task 3.1: Define calculator inputs and outputs
- **Location**:
  new calculator/domain modules under `lib/chatbot_hub_ve/usage/`,
  tests.
- **Description**: Create a pure calculation layer for editable pricing
  scenarios.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Inputs include:
    - mean input tokens/message
    - mean output tokens/message
    - input price per million
    - output price per million
    - total messages
    - margin benefit %
  - Defaults use observed means from all completed visible turns.
  - Outputs include:
    - expected input tokens
    - expected output tokens
    - expected provider cost
    - sell price after benefit
    - expected benefit
    - cost/message
    - suggested total messages for Starter, Growth, and Pro.
- **Validation**:
  - Pure-function tests for default values, manual overrides, zero/edge cases,
    and the `$100 -> 50% -> $150` example.

### Task 3.2: Add stateless calculator admin UI with reusable scenarios
- **Location**:
  `lib/chatbot_hub_ve_web/live/admin/`,
  router,
  LiveView tests.
- **Description**: Add a dense admin calculator screen or tenant sub-view that
  keeps calculations stateless but supports loading/saving reusable pricing
  scenarios.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Operators can edit every important field without leaving the page.
  - Saved scenarios can be loaded into the workspace without making each run a
    persisted calculation record.
  - The UI labels `total messages` instead of `allowance`.
  - Margin benefit % is visible and editable.
- **Validation**:
  - LiveView tests for defaults, edits, scenario save/load, and empty data.

### Task 3.3: Seed calculator defaults from real observed usage
- **Location**:
  `lib/chatbot_hub_ve/usage.ex`,
  calculator modules,
  tests.
- **Description**: Reuse completed-turn aggregation so default means reflect
  the actual all-chat average whole-turn cost, including retries and compaction.
- **Dependencies**: Tasks 3.1-3.2.
- **Acceptance Criteria**:
  - Default values use all completed visible customer turns, not only one
    workflow phase or one chat.
  - Turns that included retries or compaction contribute their total actual
    token usage to the mean.
- **Validation**:
  - Usage tests with mixed direct, planned, compacted, and retried turns.

## Sprint 4: Tier Modeling And QA

**Goal**: Turn the calculator into a reliable commercial planning tool with
clear validation against staging data.

**Demo/Validation**:
- Compare current staging usage against multiple saved scenarios.
- Confirm Starter/Growth/Pro total-message suggestions and expected benefit
  remain understandable under optimistic and conservative inputs.

### Task 4.1: Add tier modeling outputs
- **Location**:
  calculator/domain modules,
  admin LiveViews,
  tests.
- **Description**: Compute total-message recommendations for Starter, Growth,
  and Pro from scenario inputs and monthly prices.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Tiers show monthly price, suggested total messages, expected provider cost,
    expected sell price, and expected benefit at cap.
  - Pro can still display the current unlimited-commercial posture while showing
    the internal modeled cost basis.
- **Validation**:
  - Pure-function and LiveView tests across representative scenarios.

### Task 4.2: Add scenario comparison workflow
- **Location**:
  calculator/admin modules,
  tests.
- **Description**: Let operators compare at least two scenarios side by side or
  in a compact summary view.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Operators can compare saved scenarios without conflating them with
    historical audit rows.
- **Validation**:
  - UI and calculation tests.

### Task 4.3: Validate against staging usage and update runbook
- **Location**:
  `docs/deployment/staging-runbook.md`,
  QA notes in this phase plan.
- **Description**: Use staging chat history to verify that calculator defaults,
  message totals, and benefit projections remain sensible against real traces.
- **Dependencies**: Tasks 4.1-4.2.
- **Acceptance Criteria**:
  - Runbook includes calculator QA steps and expected operator checks.
  - QA records one conservative and one optimistic pricing scenario.
- **Validation**:
  - Manual staging QA plus focused Mix/LiveView tests.

## Testing Strategy

- Unit tests for calculator math, margin-benefit behavior, historical snapshot
  writes, and prompt-preview composition.
- DataCase tests for pricing scenarios, active pricing selection, and preserved
  historical attempt rows.
- LiveView tests for calculator editing, scenario save/load, labels, and safe
  admin rendering.
- Chat tests proving no automatic background compaction enqueue remains and that
  retry behavior still works after in-turn compaction failure.
- `mix precommit` after implementation, plus browser QA for new admin screens.

## Potential Risks & Gotchas

- Recomputing old stored costs from current scenario inputs would corrupt audit
  history; Phase 24 must keep historical snapshots and what-if scenarios
  separate.
- “Stateless calculator” and “saved scenarios” can be confused unless the UI
  makes clear that scenarios are global presets, not stored calculation runs.
- In-place scenario edits are simpler now but weaker for later forensic pricing
  audit; historical attempt snapshots remain the source of truth for past usage
  even when a preset has since been edited.
- Provider/model prices may differ from current public provider pricing over
  time; scenario metadata should include labels/version dates or notes so
  operators know what assumption they loaded.
- Removing the worker path must not strand already-enqueued legacy jobs or leave
  stale docs/tests implying background correctness.
- Tier “total messages” projections can look overly precise if based on too few
  completed turns; the UI should show sample size and empty/low-confidence
  states.

## Rollback Plan

- Revert the calculator UI and pricing-scenario persistence while leaving raw
  usage tokens intact.
- Re-enable prior fixed pricing assumptions if active-pricing resolution causes
  deployment risk.
- Revert compaction runtime cleanup only if in-turn-only behavior causes an
  unacceptable regression, while keeping the prompt-preview addition harmlessly
  visible.

## Implementation Notes

- Completed deterministic turn cleanup:
  - removed the normal background `ChatCompactionWorker` runtime path;
  - kept required compaction as an in-turn workflow step;
  - exposed the compaction contract first in tenant admin `Effective prompt
    preview`.
- Added global pricing scenarios with active write-time pricing selected by
  `provider + model`, while preserving historical stored attempt cost snapshots
  for audit.
- Added the global admin economics calculator with editable observed means,
  input/output prices, total messages, margin benefit %, saved global scenarios,
  and Starter/Growth/Pro message modeling.
- Updated activity/admin copy to distinguish historical stored cost from
  calculator projections and refreshed architecture/security/staging docs.
- Local verification passed:
  - focused Mix coverage for usage, prompts, attempts, and admin LiveViews;
  - `mix precommit` with `373 tests, 0 failures`;
  - compact Chromium browser smoke for `/admin/economics` with `1 passed`.
- Staging verification passed:
  - stopped the existing raw-port Kamal app before deploy to avoid the known
    bind collision;
  - deployed commit `2cc4168` to staging and applied migration
    `20260517215701_create_usage_pricing_scenarios`;
  - `http://82.39.186.26:34160/up` returned healthy;
  - executed one live `8k` long-chat compaction QA case on
    `cerebras/gpt-oss-120b` with `4` provider requests, attempt IDs
    `326,327,329,330`, current summary `32`, and `plain_text_compliance=pass`.

## Follow-Up Sprint: Operator Clarity And Calculator Ergonomics

**Goal**: Close the first manual-QA gaps without mixing broader assistant
quality work into the economics phase.

### Task F.1: Make calculator money inputs human-readable
- Display provider prices as decimal dollars such as `0.35000` and `0.75000`.
- Convert decimal inputs back to exact integer micros before persistence or
  calculation.
- Keep saved pricing scenarios and historical cost math integer-based.

### Task F.2: Make plan modeling prices editable
- Add editable Starter, Growth, and Pro monthly prices to the calculator
  workspace.
- Keep the tier order deterministic as `Starter`, `Growth`, `Pro`.
- Recalculate suggested total messages live from the edited tier prices.

### Task F.3: Clarify chat context audit vocabulary
- Show retained transcript messages/tokens, active transcript messages/tokens,
  and the current compaction decision beside the active prompt estimate.
- Make the audit text explicit that conversation memory, compact summaries, and
  retained transcript are different context sources.
- Correct the active prompt estimate so an uncompacted chat uses the same full
  active transcript that runtime would send, rather than only the last 12
  messages.

### Deferred To Phase 25
- Regional-language interpretation, product-fit judgment, repeated
  recommendation avoidance, and broader conversation-quality evaluation remain
  a dedicated later phase so Phase 24 stays about economics and observability.

### Follow-Up Verification
- Local verification passed:
  - focused tests for economics math, usage aggregation, chat-session audit, and
    admin LiveViews;
  - `mix precommit` with `375 tests, 0 failures`;
  - compact Playwright economics smoke with `4 passed` across configured
    browser profiles.
- Staging verification passed after deploying `ba4a7bc`:
  - `/up` returned healthy;
  - decimal inputs `0.35000` / `0.75000` calculated the expected
    `5_375_000` micros provider cost for the smoke scenario;
  - editable tier prices stayed ordered as Starter, Growth, Pro;
  - the latest manual QA session audit now reports
    `retained_tokens=1047`, `active_tokens=1047`,
    `decision=:not_needed`, and `active_prompt_estimate=1796`.
