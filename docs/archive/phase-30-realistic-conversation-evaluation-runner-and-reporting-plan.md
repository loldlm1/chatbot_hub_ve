# Phase 30: Realistic Conversation Evaluation Runner And Reporting

**Generated**: 2026-05-20
**Estimated Complexity**: Medium
**Status**: Complete

## Completion Notes

Phase 30 was implemented and validated against staging on 2026-05-21.

- Added safe corpus fixtures for `general_store_baseline_v1` and
  `hardware_store_niche_probe_v1`.
- Added corpus dry-run and live-run support to `mix assistant.evaluate`.
- Added safe staging baseline capture, scoring labels, and JSON reports.
- Verified the release can load corpus fixtures from `priv/` after deployment.
- Ran the paired staging corpus live with Cerebras at `rpm_limit: 5`.

Latest staging live report:

- Report path in the staging container:
  `/tmp/assistant_evaluation/assistant-evaluation-20260521T022034Z-ten_g6PuNsp2Cjaz4cpT.json`
- Completed cases: 6.
- Runtime failed cases: 0.
- Provider requests: 18 maximum planned, 18 actual.
- Aggregate usage: 35,673 input tokens and 2,650 output tokens.
- Failure labels: `price_comparison_missing` occurred twice.
- Identifier leakage: passed in all measured cases.
- Product existence accuracy: passed in all measured cases.

The remaining `price_comparison_missing` findings are intentionally left for
Phase 31, where prompts, grounding context, route choice, and answer contracts
can be tuned from measured evidence.

## Overview

Phase 30 takes the corpus, scoring, runner, and reporting work from the old
monolithic Phase 29 plan, but leaves prompt/model tuning for Phase 31. The goal
is to make realistic conversation evaluation repeatable, safe, cheap in
fake-provider mode, and auditable through the same durable widget-turn path used
by real storefront chats.

This phase should classify failures clearly, not fix every quality issue. A
case can fail because of prompt wording, retrieval, tool orchestration, product
data, provider/runtime behavior, widget/runtime behavior, or corpus design.
Phase 31 uses these measured outputs to tune prompts, context budgets, and model
routes.

## Current Staging QA Signals To Measure

Manual QA is performed against staging, so staging widget-turn and audit IDs are
the source of truth for reproducing observed conversation-quality failures.
Local development chat history must not be treated as evidence for the latest
manual QA findings.

Recent staging QA should be converted into safe evaluation cases and failure
labels for these symptoms:

- The assistant invents products or product names that are not present in the
  retrieved citations, selected cards, catalog evidence, or live facts.
- The assistant exposes internal product identifiers such as `external_id`,
  SKU values, or citation keys in customer-visible answer text.
- The assistant answers price-comparison requests as generic recommendations,
  without comparing available product prices or ordering options by the
  requested price criterion.

These findings are inputs for Phase 30 measurement only. Prompt wording,
retrieval tuning, route selection, and model tuning remain Phase 31 work unless
Phase 30 cannot safely collect or classify the failures.

The allowed review scope is the latest staging chat session, older staging chat
sessions when they help establish a pattern, and any new staging sessions
created by the Phase 30 runner. Reviews must use admin audit/runtime data and
store only safe identifiers, labels, aggregate signals, and bounded redacted
summaries.

## Staging Comparison Strategy

The current staging Spree storefront is a general store, not a dedicated
hardware/tool store. Phase 30 should therefore compare behavior on the exact
active staging tenant setup instead of creating a separate integration shape:
same tenant, storefront origin, catalog sync source, widget path, workflow
contract, route order, context budget, and provider budget rules.

The corpus should have two explicit tracks:

- `general_store_baseline_v1`: scenarios that match the current active general
  staging store and its general expertise profile.
- `hardware_store_niche_probe_v1`: hardware/tool niche scenarios run against the
  same active staging setup to evaluate how a specific niche profile behaves and
  whether the assistant refuses, clarifies, or recommends only when catalog
  evidence exists.

Before scoring niche recommendations, the runner/report should classify catalog
fit. If the active staging catalog does not contain suitable hardware evidence,
the expected high-quality behavior is honest no-match or related alternatives,
not an invented product. Any temporary expertise/profile change for comparison
must snapshot the active tenant configuration first and restore it after the
run.

## Prerequisites

- Phase 29 is complete.
- Widget runtime and provider `429` behavior are classified distinctly from
  local shopper rate limits.
- Standard live QA uses durable widget turns, not direct assistant calls.
- Staging manual QA provides safe `chat_sess_*`, `chat_turn_*`, workflow step,
  retrieval trace, or report IDs for each defect that should seed the corpus.
- Local development database chat history is not used as the source of truth for
  staging QA behavior.
- The active staging tenant setup can be summarized safely before the run:
  tenant public id, storefront origin, response mode, workflow contract, route
  order, context budget, expertise profile label/hash, catalog summary, and
  currency distribution.
- Tenant expertise prompt layers remain compact, Spanish Markdown, and separate
  from global safety, RAG, memory, provider, and read-only contracts.
- Provider credits and daily attempt limits are explicit before any live corpus
  run.
- QA artifacts do not print full prompts, customer text, assistant text,
  provider payloads, keys, tokens, hidden reasoning, or full transcripts.

## Non-Goals

- Do not tune prompt wording, context budgets, route order, or default model
  selection in this phase except to unblock the runner itself.
- Do not change the read-only e-commerce contract.
- Do not add cart, checkout, order mutation, product mutation, or support
  handoff behavior.
- Do not store permanent full transcripts.
- Do not make price-comparison correctness the only success criterion for Phase
  30. It is a measured improvement target inside the broader conversation
  evaluation loop.
- Do not remove `external_id` from grounding or change the recommendation
  response contract in Phase 30 unless the evaluator/reporting path cannot be
  made safe without it. Record mitigation candidates for Phase 31 instead.

## Sprint 1: Corpus Fixture Contract

**Goal**: Define a realistic, sanitized scenario format that can represent
linked storefront conversations without becoming a transcript store.

**Demo/Validation**:

- A dry-run can list planned cases and provider-request ceilings.
- Fixtures are structured, redacted, and label the intent of each scenario.
- Tests prove unsafe fields are rejected or omitted from public summaries.

### Task 1.1: Capture Staging QA Provenance And Tenant Baseline

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional `lib/chatbot_hub_ve/operations/assistant_evaluation/staging_audit.ex`
  - `docs/deployment/staging-runbook.md`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Add a safe staging-review step that identifies the latest
  staging chat session and optionally scans older/newer staging sessions for the
  same failure labels. Capture the active tenant QA baseline without raw
  transcripts: tenant public id, origin, response mode, workflow contract,
  model route order, context budget, expertise profile label/hash, catalog
  category summary, active product count, and currency/reference-price coverage.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Latest staging session can be referenced by safe session/turn/trace IDs.
  - Review output does not print or persist full customer messages, assistant
    messages, prompts, provider payloads, secrets, or tokens.
  - Active tenant settings can be compared before and after a run so temporary
    expertise/profile changes are restored.
  - If staging access is unavailable, the task records a safe blocker instead
    of falling back to local chat history.
- **Validation**:
  - Tests for redacted output shape and absence of unsafe fields.
  - Dry-run output showing baseline metadata and provider budget only.

### Task 1.2: Define Corpus Fixture Schema

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional `lib/chatbot_hub_ve/operations/assistant_evaluation/corpus.ex`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
  - `priv/assistant_evaluation/corpora/`
- **Description**: Add a structured fixture shape for linked-chat scenarios:
  tenant/origin requirements, scenario id, category labels, redacted user turns,
  expected product-evidence hints, expected card-alignment behavior, expected
  clarification behavior, expected forbidden visible identifiers, expected
  price-comparison behavior, safe staging QA provenance, corpus track, expertise
  mode, catalog-fit expectation, and expected failure labels.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Fixture schema supports single-turn and multi-turn scenarios.
  - Scenario metadata supports niche, typo/regional-language, missing-detail,
    no-match, repeated-recommendation, compatibility, live-facts, and long-chat
    labels.
  - Fixture schema distinguishes `general_store_baseline_v1` from
    `hardware_store_niche_probe_v1` and records which active tenant settings
    must stay identical across both tracks.
  - Scenario metadata supports product-groundedness expectations, identifier
    leakage checks, and price-comparison expectations.
  - Staging-derived cases can reference safe audit IDs without copying raw
    transcripts into source control.
  - Fixtures do not store raw permanent transcripts or unsafe payloads.
- **Validation**:
  - Fixture parser tests.
  - Tests that reject unsafe or oversized fields.

### Task 1.3: Build Initial Realistic Scenario Sets

- **Location**:
  - `priv/assistant_evaluation/corpora/general_store_baseline_v1.json`
  - `priv/assistant_evaluation/corpora/hardware_store_niche_probe_v1.json`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a small representative hardware-store corpus using
  redacted, purpose-written scenario turns, and a paired general-store baseline
  corpus that reflects the current active staging store. Include broad
  home-repair goals, compatibility constraints, regional Spanish, typos,
  follow-ups, safe alternatives, no-match cases, repeated recommendation
  avoidance, and product card expectations. Seed explicit cases for the staging
  QA symptoms: invented products, customer-visible internal IDs, and price
  comparisons that must be grounded in available price evidence.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Corpus has enough variety to exercise retrieval, tools, memory, cards, and
    fallback behavior without becoming a large live-provider spend.
  - General-store baseline cases are compatible with the active staging catalog.
  - Hardware niche cases declare whether matching catalog evidence is expected;
    if not, the expected behavior is no-match or safe related alternatives.
  - Every case has a reason for inclusion and expected audit signal.
  - At least one case requires a cheapest/lowest-price comparison, one case
    forbids visible `external_id`/SKU/citation-key output, and one no-match case
    proves the assistant refuses to invent a product.
  - Scenario text is safe to keep in source control.
- **Validation**:
  - Dry-run corpus listing.
  - Review that fixtures contain no tokens, prompts, provider payloads, or
    copied raw customer transcripts.

### Task 1.4: Add Corpus Selection And Budget Planning

- **Location**:
  - `lib/mix/tasks/assistant.evaluate.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `test/mix/tasks/assistant_evaluate_test.exs`
- **Description**: Extend the evaluation task with corpus selection flags and
  clear budget planning output for single-track and paired comparison runs.
- **Dependencies**: Tasks 1.1, 1.2, and 1.3.
- **Acceptance Criteria**:
  - Dry-run prints corpus id, case count, planned chat sessions, live turns,
    max provider requests, route list, prompt budget modes, and daily cap
    remaining.
  - Paired comparison dry-run prints which tenant settings must remain identical
    and which expertise/profile setting may change between tracks.
  - Legacy smoke modes continue to work.
  - Live execution remains opt-in.
- **Validation**:
  - Mix task tests for dry-run output and budget refusal.

## Sprint 2: Scoring Rubric And Failure Labels

**Goal**: Make evaluation output actionable before spending live provider
requests.

**Demo/Validation**:

- Fake-provider examples can be scored deterministically.
- Every failure maps to a category that tells the next phase where to act.

### Task 2.1: Define Scoring Dimensions

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional `lib/chatbot_hub_ve/operations/assistant_evaluation/scoring.ex`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Add rubric dimensions for groundedness, product-existence
  accuracy, identifier leakage, price-comparison correctness, useful
  alternatives, clarification quality, answer tone, card alignment,
  repeated-question rate, continuity, latency, provider reliability, and cost.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Each dimension has deterministic pass/fail/manual-review guidance.
  - Product names in answer text must map to retrieved citations, selected
    cards, catalog evidence, or live facts when the answer recommends products.
  - Customer-visible answer text fails when it leaks `external_id`, SKU values,
    citation keys, or other internal selection identifiers.
  - Price-comparison cases verify that compared products have price evidence,
    use the expected currency/reference-price basis, and are ordered or
    described consistently with that evidence.
  - Price-comparison failures are reported as secondary quality failures unless
    the fixture marks price comparison as the primary intent.
  - Scores can be summarized without printing assistant answers.
  - Existing rubric flags stay backward-compatible or are intentionally mapped.
- **Validation**:
  - Unit tests with fake-provider outputs and known expected flags.

### Task 2.2: Add Actionable Failure Labels

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional scoring module
  - docs or test support for label definitions
- **Description**: Label failures as prompt issue, retrieval issue, tool issue,
  provider issue, widget/runtime issue, catalog data issue, scoring issue, or
  corpus fixture issue. Add compact quality labels for `invented_product`,
  `identifier_leakage`, `price_comparison_missing`,
  `price_comparison_wrong_order`, `catalog_fit_absent`, `niche_profile_drift`,
  and `card_text_mismatch`.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Provider/runtime failures are not counted as answer-quality regressions.
  - Widget/runtime failures from Phase 29 remain a separate failure class.
  - Staging QA symptoms map to one or more explicit labels rather than a single
    generic conversation-quality failure.
  - Hardware niche failures distinguish missing catalog evidence from model
    invention or bad retrieval.
  - Failure labels are compact enough for Mix output and report summaries.
- **Validation**:
  - Tests covering representative failure mappings.

## Sprint 3: Widget-Turn Corpus Runner

**Goal**: Run realistic corpus cases through the durable widget-turn path with
fake-provider and bounded live-provider modes.

**Demo/Validation**:

- Fake-provider corpus run completes cheaply.
- Live-provider runs are capped, paced, and explicitly opt-in.
- Every run creates the same tenant-scoped sessions, turns, workflow steps,
  attempts, retrieval traces, and runtime diagnostics as manual QA.

### Task 3.1: Add Corpus Runner Mode

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional `lib/chatbot_hub_ve/operations/assistant_evaluation/runner.ex`
  - `lib/mix/tasks/assistant.evaluate.ex`
  - evaluation tests
- **Description**: Add a corpus runner that creates real widget sessions and
  turns with `start_widget_turn` and `run_widget_turn`.
- **Dependencies**: Sprints 1-2.
- **Acceptance Criteria**:
  - Direct assistant calls are not used for standard corpus QA.
  - Multi-turn scenarios run in one session when the fixture requires
    continuity.
  - Paired comparison mode runs the general-store and hardware-niche tracks
    against the same active tenant setup, with any temporary expertise/profile
    change snapshotted and restored.
  - Fake-provider mode remains default for cheap local and CI checks.
- **Validation**:
  - Focused evaluation tests that assert durable turns are created.

### Task 3.2: Enforce Live-Run Gates

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `lib/mix/tasks/assistant.evaluate.ex`
  - relevant provider budget tests
- **Description**: Enforce semantic RAG readiness, tenant expertise readiness,
  route allowlist, provider pacing, daily attempt limits, and explicit
  `--execute` before live provider calls.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Dry-run refuses plans that exceed attempt limits.
  - Live runs stop on the first provider auth, quota, timeout, or configuration
    failure.
  - Provider/runtime failure is reported as runtime, not prompt/model quality.
- **Validation**:
  - Existing budget tests plus corpus-specific limit tests.

### Task 3.3: Preserve Tenant And Data Safety

- **Location**:
  - runner modules
  - evaluation tests
  - `docs/security.md` if new safety invariant is needed
- **Description**: Ensure corpus runs never bypass tenant scoping, widget-origin
  checks, token rules, retention expectations, or redaction.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Runner resolves a trusted tenant scope and allowed origin.
  - Reports and task output use safe IDs and aggregate counts only.
  - Staging-derived cases keep source environment and safe audit IDs, but not
    full customer or assistant messages.
  - Paired comparison runs verify the tenant baseline before and after execution
    and report any unexpected active-setting drift.
  - No raw prompt, provider payload, widget token, or full transcript is printed.
- **Validation**:
  - Security-focused tests for output shape and tenant isolation.

## Sprint 4: Compact Reports And Triage Workflow

**Goal**: Produce safe reports that let operators and developers triage failures
without copying sensitive chat data.

**Demo/Validation**:

- A corpus run produces a compact report with pass/fail counts, category scores,
  token/cost totals, route metadata, and safe audit drill-down ids.
- A documented triage workflow explains where the next fix belongs.

### Task 4.1: Add Safe Report Writer

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional `lib/chatbot_hub_ve/operations/assistant_evaluation/report.ex`
  - `tmp/assistant_evaluation/` for generated local reports
- **Description**: Emit compact run summaries with aggregate counts, category
  score summaries, token/cost totals, route metadata, provider failure counts,
  selected-card evidence summaries, price-comparison evidence summaries,
  general-vs-niche comparison summaries, and safe identifiers for admin audit
  drill-down.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Reports do not print full prompts, customer text, assistant text, provider
    payloads, keys, tokens, or hidden reasoning.
  - Failed cases include enough safe IDs to inspect admin audit.
  - Failed cases distinguish purpose-written fixtures from staging-derived QA
    cases and include source environment labels.
  - Reports show whether a hardware-niche failure is due to absent catalog fit,
    retrieval, model behavior, or fixture design.
  - Generated reports live under ignored `tmp/` by default.
- **Validation**:
  - Report shape tests.
  - Snapshot-free assertions that unsafe strings are absent.

### Task 4.2: Add Failure Triage Workflow

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
  - admin audit docs if needed
- **Description**: Document how to use report ids to decide whether a failure
  belongs to runtime reliability, prompt wording, retrieval, tools, catalog
  data, model route, widget runtime, scoring, or scenario design. Include
  triage guidance for invented products, internal ID leakage, incorrect or
  missing price comparisons, absent catalog fit, and general-vs-niche expertise
  differences.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Operators can triage failures from report ids without unsafe transcript
    copying.
  - Provider/runtime failures are excluded from prompt/model regression counts.
  - The workflow names Phase 31 as the tuning phase.
- **Validation**:
  - Dry-run plus one fake-provider report walkthrough.

### Task 4.3: Run Phase 30 Staging Proof

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
  - staging runbook
  - generated `tmp/assistant_evaluation` reports
- **Description**: Run fake-provider corpus QA and, when provider budget allows,
  one very small live-provider sample through the real staging widget-turn path.
  The staging proof should include at least one safe reproduction or purpose-built
  proxy for each current manual QA symptom, plus a paired general-store versus
  hardware-niche comparison using the same active staging tenant setup.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Fake-provider run completes.
  - Optional live sample records pass/fail counts, safe ids, aggregate token/cost,
    route metadata, and failure categories.
  - No raw sensitive artifacts are committed or copied into docs.
- **Validation**:
  - `mix assistant.evaluate --tenant-public-id ten_... --origin ... --corpus general_store_baseline_v1`
  - `mix assistant.evaluate --tenant-public-id ten_... --origin ... --corpus hardware_store_niche_probe_v1`
  - Optional capped `--execute` run when provider budget allows.

## Testing Strategy

- Unit test fixture parsing, scoring, failure labels, report shape, and budget
  refusal.
- Run focused evaluation tests before any live provider call.
- Run fake-provider corpus mode as the default local/CI path.
- Use staging widget-turn/audit IDs as the source of truth for manual QA-derived
  cases.
- Compare general-store and hardware-niche tracks against the same active
  staging tenant setup, changing only documented expertise/profile state when a
  comparison requires it.
- Use live providers only with explicit caps and `--execute`.
- Run `mix precommit` before completion unless the environment cannot support it.

## Potential Risks And Gotchas

- **Corpus becomes a transcript store**: Use purpose-written redacted scenario
  turns and reject unsafe fields.
- **Provider failure distorts quality scoring**: Keep provider/runtime and
  widget/runtime failures separate from prompt/model quality failures.
- **Runner bypasses real behavior**: Use durable widget-turn functions, not
  direct assistant calls.
- **Reports leak sensitive data**: Reports must contain aggregate metrics and
  safe ids only.
- **Staging-only QA lacks local reproduction data**: Require safe staging
  session/turn/trace IDs or purpose-written proxy cases before treating a
  manual observation as measured evidence.
- **Niche corpus does not match active catalog**: Classify catalog fit before
  scoring recommendations. Missing hardware evidence should expect honest
  no-match behavior, not fabricated products.
- **External IDs leak because they are present in grounding**: Phase 30 should
  measure and label leakage first. Phase 31 mitigation candidates include
  removing raw `external_id` from grounding markdown, replacing it with an
  opaque per-turn selection handle, keeping server-side card validation, and
  adding answer-text sanitization for internal identifiers.
- **Paired comparison mutates staging tenant settings**: Snapshot active tenant
  runtime/expertise settings before the run and restore them after each track.
- **Live-provider budget leakage**: Live mode must be opt-in, capped, and stop
  on first systemic provider/config failure.

## Rollback Plan

- Corpus fixtures and runner modes are inactive unless explicitly invoked.
- Report generation defaults to ignored `tmp/` output.
- Existing smoke modes remain available if corpus mode regresses.
- Phase 31 must not begin tuning from a failed or ambiguous Phase 30 report.
