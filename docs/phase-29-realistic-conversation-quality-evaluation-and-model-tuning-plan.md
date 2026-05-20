# Phase 29: Realistic Conversation Quality Evaluation And Model Tuning

**Generated**: 2026-05-20
**Estimated Complexity**: High
**Status**: Planned

## Overview

Phase 29 builds the realistic conversation-quality loop after Phase 27 made
widget turns auditable and Phase 28 clarified tenant expertise semantics.

The phase starts with a runtime preflight from the final Phase 28 manual QA:
provider-side assistant rate limits must be clearly distinguished from local
shopper message limits before broad corpus runs. Otherwise corpus failures can
look like shopper spam, widget unavailability, or prompt/model regressions when
the real issue is an upstream provider `429`.

After that preflight, Phase 29 creates a repeatable corpus for realistic
storefront conversations, evaluates groundedness and card alignment through the
durable widget-turn path, and uses measured results to tune planner prompts,
final-answer prompts, context budgets, and model route choices.

## Prerequisites

- Phase 28 is complete and archived.
- Standard live QA uses durable widget turns, not direct assistant calls.
- Tenant expertise prompt layers remain compact, Spanish Markdown, and separate
  from global safety, RAG, memory, provider, and read-only contracts.
- Provider credits and daily attempt limits are explicit before any live corpus
  run.
- No cart, checkout, order mutation, product mutation, or support handoff is
  added.
- QA artifacts do not print full prompts, customer text, assistant text,
  provider payloads, keys, tokens, or hidden reasoning.

## Current Findings Carried From Phase 28

- Manual QA on 2026-05-20 produced a failed visible widget turn:
  `chat_turn_7vUs9DFJ0xzvWtnVppup2kYp` in session
  `chat_sess_0bQiy8TEIo6DY5zdbd7FIICp`.
- The failed provider attempt was `492`, phase `planner`, provider/model
  `cerebras / gpt-oss-120b`, HTTP `429`, `error_type=rate_limited`, with a
  recorded provider pacing gap of `1100ms` and `wait_ms=0`.
- The widget currently maps local `rate_limited` and provider
  `assistant_rate_limited` to the same shopper-facing status/copy, including
  the bottom `Demasiados mensajes` state.
- That classification is too ambiguous for corpus QA. A provider `429` should
  be temporary assistant/provider saturation, not proof that the shopper sent
  too many widget messages.

## Sprint 1: Widget Provider Rate-Limit UX And Audit Preflight

**Goal**: Make provider-side assistant throttling visible, retryable, and
auditable without confusing it with local widget message limits.

**Demo/Validation**:

- A local widget message-limit failure still uses shopper-message-limit copy.
- A provider `429` uses assistant/provider saturation copy and avoids blaming
  the shopper.
- Retry UI respects a server-provided retry delay or conservative cooldown.
- Admin audit shows one shopper-visible turn with the internal provider attempt,
  workflow phase, provider, model, HTTP status, and retry classification.

### Task 1.1: Split public rate-limit classification

- **Location**:
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/turn_stream_controller.ex`
  - `lib/chatbot_hub_ve_web/controllers/api/v1/widget/message_stream_controller.ex`
  - `lib/chatbot_hub_ve_web/plugs/widget_rate_limit.ex`
  - relevant widget API controller tests
- **Description**: Keep local widget throttling as `rate_limited`, but expose
  provider-side LLM throttling as `assistant_rate_limited` with safe retry
  metadata when available.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Local widget request throttling returns the existing local rate-limit code
    and retry header.
  - Provider LLM `rate_limited` errors return `assistant_rate_limited`.
  - The public payload may include bounded retry/cooldown metadata, but never
    provider payloads, prompts, customer text, keys, or tokens.
- **Validation**:
  - Focused widget API/controller tests for both rate-limit classes.

### Task 1.2: Update widget status, copy, and retry cooldown

- **Location**:
  - `assets/js/widget_frame.js`
  - `assets/css/widget.css`
  - `.qa/web/tests/staging-widget.spec.mjs`
- **Description**: Render distinct customer-facing states for local shopper
  throttling vs temporary assistant/provider saturation. Prevent immediate
  retry loops when a retry delay is known or when a conservative cooldown is
  required.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - `rate_limited` keeps shopper-message-limit copy.
  - `assistant_rate_limited` uses neutral assistant/provider saturation copy.
  - The header state does not show the assistant as fully unavailable when the
    failed turn is retryable.
  - The retry button is disabled or countdown-gated during cooldown, then
    becomes available.
  - Restored failed turns keep the correct public classification and retry path.
- **Validation**:
  - Focused widget JS/browser QA for status text, retry behavior, and restored
    failed turns.

### Task 1.3: Add provider cooldown handling after upstream 429

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider_pacer.ex`
  - `lib/chatbot_hub_ve/llm/provider_correlation.ex`
  - `lib/chatbot_hub_ve/llm/providers/cerebras.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `test/chatbot_hub_ve/llm/provider_pacer_test.exs`
  - provider-specific tests
- **Description**: Capture safe provider retry hints when present and teach the
  provider pacer to apply a temporary per-tenant/provider/model cooldown after
  upstream `429`.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - `Retry-After` or equivalent safe headers are parsed when available.
  - A provider `429` updates a bounded cooldown for the tenant/provider/model
    route.
  - Cooldown metadata is available to audit and widget public retry state
    without unsafe payloads.
  - Missing retry hints fall back to a conservative bounded cooldown.
- **Validation**:
  - Provider pacer tests for per-route cooldown, expiry, and tenant isolation.
  - Provider tests for safe retry metadata extraction.

### Task 1.4: Clarify admin audit for provider throttling

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Ensure operators can see provider `429` as an internal
  provider attempt failure for one visible widget turn.
- **Dependencies**: Tasks 1.1 and 1.3.
- **Acceptance Criteria**:
  - Turn/session audit shows visible turn count separately from provider
    request count.
  - Provider throttling displays workflow phase, provider, model, HTTP status,
    and cooldown/retry classification.
  - Audit output stays redacted and does not expose prompts or raw messages.
- **Validation**:
  - Focused admin LiveView tests.

### Task 1.5: Run staging provider-rate-limit QA

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `.qa/web/tests/staging-widget.spec.mjs`
  - release eval or safe admin audit commands
- **Description**: Prove the rate-limit distinction through the real storefront
  widget path before broad corpus work begins.
- **Dependencies**: Tasks 1.1-1.4.
- **Acceptance Criteria**:
  - Staging QA confirms local throttling and provider throttling render
    different public states.
  - Provider throttling is auditable without raw transcripts or prompts.
  - Retry cooldown prevents immediate retry loops.
- **Validation**:
  - Focused Playwright smoke.
  - One bounded live widget-turn QA when provider budget allows.

## Sprint 2: Realistic Corpus And Scoring Design

**Goal**: Define the conversation scenarios and scoring rubric before tuning
prompts or model routes.

**Demo/Validation**:

- Corpus fixtures cover realistic hardware-store behavior without storing raw
  permanent transcripts.
- Each scenario has explicit expected evidence, card-alignment expectations, and
  failure labels.

### Task 2.1: Define corpus fixture schema

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `test/support` or `priv/assistant_evaluation`
  - relevant evaluation tests
- **Description**: Create a structured fixture shape for linked-chat scenarios:
  tenant, origin, redacted user turns, expected tool behavior, expected product
  evidence, and scoring expectations.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Fixtures avoid raw permanent transcripts and unsafe payloads.
  - Scenario metadata supports niche, typo/regional-language, missing-detail,
    no-match, repeated-recommendation, and long-chat labels.
- **Validation**:
  - Fixture parser/unit tests.

### Task 2.2: Build initial realistic scenario set

- **Location**:
  - `priv/assistant_evaluation` or docs-backed scenario fixtures
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a small but representative corpus for hardware-store
  conversations, including broad repair goals, compatibility constraints,
  regional Spanish, typos, follow-ups, safe alternatives, and no-match cases.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Corpus includes single-turn and linked multi-turn scenarios.
  - Scenarios focus on generalized expertise and product grounding, not exact
    keyword stuffing.
  - Every scenario has a clear reason for inclusion and expected audit signal.
- **Validation**:
  - Dry-run corpus listing.

### Task 2.3: Define scoring rubric and failure labels

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - docs or test support for score definitions
- **Description**: Score groundedness, useful alternatives, clarification
  quality, answer tone, card alignment, repeated-question rate, continuity,
  latency, and cost.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Each score has deterministic pass/fail guidance.
  - Failures map to actionable labels such as prompt issue, retrieval issue,
    tool issue, provider issue, widget/runtime issue, or corpus fixture issue.
- **Validation**:
  - Scoring unit tests with fake-provider examples.

## Sprint 3: Widget-Turn Evaluation Runner And Reporting

**Goal**: Run the corpus through the durable widget-turn path and produce
compact, auditable reports.

**Demo/Validation**:

- Fake-provider corpus run completes cheaply.
- Live-provider runs are capped, provider-paced, and explicitly opt-in.
- Reports link failures to safe prompt manifests, workflow steps, tools, cards,
  token/cost usage, and runtime diagnostics.

### Task 3.1: Add corpus runner mode

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `lib/mix/tasks/assistant.evaluate.ex`
  - evaluation tests
- **Description**: Add a corpus runner that creates real widget turns and
  supports dry-run, fake-provider, and bounded live-provider modes.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Runner uses `start_widget_turn` and `run_widget_turn`.
  - Direct assistant calls are not used for standard corpus QA.
  - Live mode enforces daily attempt limits and provider pacing.
- **Validation**:
  - Focused evaluation tests.

### Task 3.2: Record compact evaluation reports

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional persisted evaluation report module if needed
- **Description**: Emit compact run summaries with pass/fail counts,
  category-level score summaries, aggregate token/cost counts, route metadata,
  and safe identifiers for audit drill-down.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Reports do not print full prompts, customer text, assistant text, provider
    payloads, keys, tokens, or hidden reasoning.
  - Failed cases include enough safe IDs to inspect admin audit.
- **Validation**:
  - Evaluation report tests.

### Task 3.3: Add failure triage workflow

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - admin audit screens if needed
- **Description**: Document and support a repeatable workflow for deciding
  whether a failure belongs to runtime reliability, prompt wording, retrieval,
  tools, catalog data, model route, or scenario design.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Operators can triage failures from report IDs without unsafe transcript
    copying.
  - Provider/runtime failures are not treated as prompt/model regressions.
- **Validation**:
  - Dry-run and one manual audit walkthrough.

## Sprint 4: Prompt, Context, And Model Route Tuning

**Goal**: Tune only from measured corpus results, not isolated manual examples.

**Demo/Validation**:

- Baseline scores exist before changes.
- Each prompt/context/model change has a before/after report.
- Recommendations include quality, latency, and cost tradeoffs.

### Task 4.1: Capture baseline route results

- **Location**:
  - evaluation runner and reports
  - `docs/llm-provider-evaluation.md`
- **Description**: Run the corpus in fake-provider mode and, when budget
  allows, a capped live-provider sample for approved Cerebras/OpenRouter routes.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Baseline includes quality, latency, cost, provider failure rate, and card
    alignment metrics.
  - Live results are clearly separated from fake-provider results.
- **Validation**:
  - Baseline report review.

### Task 4.2: Tune prompt and context budgets

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - relevant prompt/context tests
- **Description**: Adjust planner/final-answer wording, tenant expertise
  placement, memory recall, and context budgets only where corpus failures
  justify the change.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Each change has a named failure category it addresses.
  - Prompt token growth is bounded and recorded.
  - Global safety/read-only rules remain system-owned.
- **Validation**:
  - Focused prompt tests plus before/after corpus report.

### Task 4.3: Recommend default model route and reasoning policy

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - LLM route configuration if changed
  - model routing tests if changed
- **Description**: Compare approved routes and recommend default provider,
  model, reasoning level, fallback, and budget settings.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Recommendation includes quality, latency, cost, provider reliability, and
    auditability tradeoffs.
  - Any config change remains reversible and tenant-safe.
- **Validation**:
  - Focused route/config tests if changed.

## Sprint 5: Staging QA And Phase 30 Handoff

**Goal**: Prove the Phase 29 loop on staging and leave clear criteria for the
next phase.

**Demo/Validation**:

- One bounded live corpus sample runs through the real widget.
- Admin audit can explain every failed case without unsafe data exposure.
- The roadmap records the selected defaults and the next improvement boundary.

### Task 5.1: Run bounded staging corpus QA

- **Location**:
  - staging runbook
  - evaluation reports
- **Description**: Run a small live corpus sample with explicit provider budget
  and inspect the highest-risk failures through admin audit.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - QA records pass/fail counts, failure categories, aggregate token/cost, and
    route metadata.
  - Provider/runtime failures remain distinct from answer-quality failures.
- **Validation**:
  - Bounded live widget-turn QA.

### Task 5.2: Update roadmap and provider evaluation docs

- **Location**:
  - `docs/next-integration-roadmap.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Capture the final route recommendation, prompt/context
  changes, remaining corpus gaps, and suggested Phase 30 boundary.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Roadmap records Phase 29 completion criteria.
  - Provider evaluation doc records the measured recommendation.
- **Validation**:
  - Documentation review.

## Testing Strategy

- Run focused tests for changed contexts and controllers while implementing.
- Run `mix precommit` before completion unless a change is documentation-only.
- For widget UI changes, run compact Playwright smoke through
  `token-efficient-web-qa` or the project `.qa/web` harness.
- For evaluation changes, run fake-provider corpus tests before any live
  provider QA.
- For live QA, cap daily attempts, use durable widget turns, and report only
  safe IDs plus aggregate counts.

## Potential Risks And Gotchas

- **Provider rate limits distort model quality**: Treat provider `429`,
  provider timeout, and local widget throttling as runtime categories before
  scoring answer quality.
- **Corpus overfits one store**: Start with hardware-store cases from manual QA,
  but label scenarios so more niches can be added without changing the runner.
- **Prompt bloat**: Any prompt/context change must include a before/after token
  estimate and corpus reason.
- **Unsafe QA artifacts**: Reports must avoid raw transcripts, full prompts,
  provider payloads, keys, tokens, and hidden reasoning.
- **Live-provider budget leakage**: Live corpus mode must require explicit caps
  and should remain opt-in.
- **Read-only boundary drift**: Do not add cart, checkout, order mutation,
  product mutation, or support handoff behavior during Phase 29.

## Rollback Plan

- Revert widget public-copy/retry changes independently if provider-rate-limit
  UX regresses.
- Disable adaptive provider cooldown through configuration or revert to the
  fixed min-gap pacer if cooldown behavior causes runtime issues.
- Keep corpus/evaluation fixtures inactive by default if reporting regresses.
- Revert prompt/context/model route changes using the before/after corpus report
  to identify the offending change.
- Leave archived Phase 28 intact; Phase 29 should not require schema changes.
