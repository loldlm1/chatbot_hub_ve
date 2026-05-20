# Phase 30: Realistic Conversation Evaluation Runner And Reporting

**Generated**: 2026-05-20
**Estimated Complexity**: Medium
**Status**: Planned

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

## Prerequisites

- Phase 29 is complete.
- Widget runtime and provider `429` behavior are classified distinctly from
  local shopper rate limits.
- Standard live QA uses durable widget turns, not direct assistant calls.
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

## Sprint 1: Corpus Fixture Contract

**Goal**: Define a realistic, sanitized scenario format that can represent
linked storefront conversations without becoming a transcript store.

**Demo/Validation**:

- A dry-run can list planned cases and provider-request ceilings.
- Fixtures are structured, redacted, and label the intent of each scenario.
- Tests prove unsafe fields are rejected or omitted from public summaries.

### Task 1.1: Define Corpus Fixture Schema

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - optional `lib/chatbot_hub_ve/operations/assistant_evaluation/corpus.ex`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
  - `priv/assistant_evaluation/corpora/`
- **Description**: Add a structured fixture shape for linked-chat scenarios:
  tenant/origin requirements, scenario id, category labels, redacted user turns,
  expected product-evidence hints, expected card-alignment behavior, expected
  clarification behavior, and expected failure labels.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Fixture schema supports single-turn and multi-turn scenarios.
  - Scenario metadata supports niche, typo/regional-language, missing-detail,
    no-match, repeated-recommendation, compatibility, live-facts, and long-chat
    labels.
  - Fixtures do not store raw permanent transcripts or unsafe payloads.
- **Validation**:
  - Fixture parser tests.
  - Tests that reject unsafe or oversized fields.

### Task 1.2: Build Initial Realistic Scenario Set

- **Location**:
  - `priv/assistant_evaluation/corpora/hardware_store_v1.json`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a small representative hardware-store corpus using
  redacted, purpose-written scenario turns. Include broad home-repair goals,
  compatibility constraints, regional Spanish, typos, follow-ups, safe
  alternatives, no-match cases, repeated recommendation avoidance, and product
  card expectations.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Corpus has enough variety to exercise retrieval, tools, memory, cards, and
    fallback behavior without becoming a large live-provider spend.
  - Every case has a reason for inclusion and expected audit signal.
  - Scenario text is safe to keep in source control.
- **Validation**:
  - Dry-run corpus listing.
  - Review that fixtures contain no tokens, prompts, provider payloads, or
    copied raw customer transcripts.

### Task 1.3: Add Corpus Selection And Budget Planning

- **Location**:
  - `lib/mix/tasks/assistant.evaluate.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `test/mix/tasks/assistant_evaluate_test.exs`
- **Description**: Extend the evaluation task with corpus selection flags and
  clear budget planning output.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Dry-run prints corpus id, case count, planned chat sessions, live turns,
    max provider requests, route list, prompt budget modes, and daily cap
    remaining.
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
- **Description**: Add rubric dimensions for groundedness, useful alternatives,
  clarification quality, answer tone, card alignment, repeated-question rate,
  continuity, latency, provider reliability, and cost.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Each dimension has deterministic pass/fail/manual-review guidance.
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
  corpus fixture issue.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Provider/runtime failures are not counted as answer-quality regressions.
  - Widget/runtime failures from Phase 29 remain a separate failure class.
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
  and safe identifiers for admin audit drill-down.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Reports do not print full prompts, customer text, assistant text, provider
    payloads, keys, tokens, or hidden reasoning.
  - Failed cases include enough safe IDs to inspect admin audit.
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
  data, model route, widget runtime, scoring, or scenario design.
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
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Fake-provider run completes.
  - Optional live sample records pass/fail counts, safe ids, aggregate token/cost,
    route metadata, and failure categories.
  - No raw sensitive artifacts are committed or copied into docs.
- **Validation**:
  - `mix assistant.evaluate --tenant-public-id ten_... --origin ... --corpus hardware_store_v1`
  - Optional capped `--execute` run when provider budget allows.

## Testing Strategy

- Unit test fixture parsing, scoring, failure labels, report shape, and budget
  refusal.
- Run focused evaluation tests before any live provider call.
- Run fake-provider corpus mode as the default local/CI path.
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
- **Live-provider budget leakage**: Live mode must be opt-in, capped, and stop
  on first systemic provider/config failure.

## Rollback Plan

- Corpus fixtures and runner modes are inactive unless explicitly invoked.
- Report generation defaults to ignored `tmp/` output.
- Existing smoke modes remain available if corpus mode regresses.
- Phase 31 must not begin tuning from a failed or ambiguous Phase 30 report.
