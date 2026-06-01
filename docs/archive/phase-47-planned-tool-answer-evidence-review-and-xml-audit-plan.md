# Plan: Phase 47 Planned Tool Answer Evidence Review And XML Audit

**Generated**: 2026-06-01
**Estimated Complexity**: High

## Overview

Phase 47 turns the current planned native-tool workflow into a clearer,
planner-led, bounded `planned_tool_answer` runtime.

The staging failure that motivated this phase was not caused by missing context.
The app already had `Memory`, `WorkflowState`, planner grounding, tool-chain
summary, and an evidence contract. The failure came from the workflow treating
those signals as prompt hints instead of a deterministic attempt contract. At
the same time, server-side evidence could be marked `sufficient` just because
RAG returned usable catalog candidates, even when the planner had not verified
that the normalized query and returned products actually matched the user's
intent.

This phase keeps semantic decisions with planner attempts, but makes attempt
kinds, caps, duplicate-query rules, deadlines, and terminal routing
server-owned. The target flow is:

```text
initial_plan
  -> tool attempt
  -> server evidence packet
  -> evidence_review
  -> optional second tool attempt only for materially revised query
  -> terminal_decision when needed
  -> final_answer
```

There are three deterministic planner attempt kinds:

- `initial_plan`
- `evidence_review`
- `terminal_decision`

They are not all mandatory for every turn. The server invokes only the needed
attempt kinds, with a maximum of three planner calls per widget turn.

## Product Decisions

- The active runtime should be canonically named `planned_tool_answer`.
  `planned_answer` is old-data compatibility only: persisted values should be
  migrated or normalized at read/write boundaries, and active settings, code,
  docs, tests, and audit metadata should use `planned_tool_answer`.
- Legacy unused planned-workflow code should be removed rather than kept as
  fallback context.
- Planner attempts own semantic decisions: intent, normalized query, whether
  evidence matches, whether another search is justified, whether to clarify,
  and whether to answer.
- Server code owns invariants: attempt kind, max planner calls, max tool
  rounds, materially-different query checks, deadline checks, allowed actions,
  status finalization, tenant safety, and audit persistence.
- `evidence_status = sufficient` should no longer mean "ready to answer." It
  should mean only that the server found usable catalog candidates.
- The planner should judge evidence fitness through `evidence_review`.
- `evidence_review` may request a second tool round only when the revised
  normalized query is materially different from prior executed queries.
- Maximum planner attempts for this phase is fixed at three:
  `initial_plan -> evidence_review -> terminal_decision`.
- Remove tenant-facing native tool round controls once the workflow owns the
  fixed cap.
- Tool progress text should be model-generated but safe and short. It should be
  displayed as a transient widget status/progress message, not as a permanent
  assistant chat bubble and not as hidden chain-of-thought.
- Product evidence shown to the planner should include bounded title,
  description excerpt, VES price, USD price, availability, and match signals.
- XML-style sections should be used for prompt and audit clarity, with
  canonical English tag names and enum values for machine-facing control fields.
  Natural-language instruction text, examples, and customer-visible copy should
  remain in the user's language, normally Spanish for the current storefront
  traffic. This avoids having multiple translated names for the same workflow
  state while still keeping the assistant's user-facing language natural.
- Internal validation and provider structured outputs remain JSON Schema backed.
- Pretty prompt/audit rendering should improve the admin UX shown in attempt
  layer views.
- Add internal prompt/evidence contract versioning and migrations only where
  they materially improve compatibility or audit. This phase does not change the
  external read-only e-commerce integration contract.
- Token and cost accounting should prefer OpenRouter provider-reported usage as
  the source of truth. Local token estimates remain useful for preflight budget
  checks, but completed attempts should store provider usage provenance,
  provider-reported cost, cache/reasoning breakdowns, and reconciliation status.

## Current Codebase Findings

- `ChatbotHubVe.Chat.Runtime.PlannedWorkflow` currently lets planner
  `tool_assessment` output drive the loop even after workflow state has enough
  information to stop.
- `ChatbotHubVe.Chat.Runtime.WorkflowState` already tracks tool rounds,
  allowed next actions, evidence status, tool progress, terminal state, and
  compact chain state, but it is still mainly prompt context rather than a
  routing reducer.
- `ChatbotHubVe.Chat.EvidenceBuilder` marks evidence as `sufficient` when
  candidates exist, filters pass, no weak-match rule trips, and tools did not
  fail. This is useful retrieval status but not a semantic answer-readiness
  judgement.
- `ChatbotHubVe.Chat.EvidenceContract` is already XML-wrapped JSON and includes
  title, price, reference price, availability, score, and evidence counts, but
  product descriptions and normalized VES/USD fields are not yet planner-facing.
- `ChatbotHubVe.Chat.Runtime.ToolChainSummary` already captures compact
  executed query history and can support duplicate-query prevention.
- `ChatbotHubVe.Chat.PlannerDecision` has a strict JSON Schema for planner
  output and already includes `turn_action`, `normalized_query`,
  `tool_objective`, `evidence_gap`, and `memory_patch`.
- `ChatbotHubVe.Chat.PromptBuilder` already renders dynamic phase layers and
  source token estimates, but the admin attempt view currently displays dense
  inline JSON inside XML tags, which is hard to audit.
- `docs/deployment/staging-runbook.md` states that `planned_tool_answer` is
  historical terminology only. Phase 47 should intentionally revisit that
  naming if it becomes the clearest internal runtime label.
- `ChatbotHubVe.LLM.Providers.OpenRouter` already reads
  `usage.prompt_tokens`, `usage.completion_tokens`, and `usage.total_tokens`
  from successful non-streaming responses, then stores them through
  `LLM.Attempts`.
- `ChatbotHubVe.LLM.Providers.OpenRouter.StreamParser` already captures usage
  from stream frames when OpenRouter includes usage in the final stream payload.
- `ChatbotHubVe.LLM.CostEstimator` currently computes `estimated_cost_micros`
  from local pricing data rather than using OpenRouter's provider-reported
  charged cost.
- `Usage.record_llm_attempt/2` rolls attempt token and cost fields into
  tenant-scoped usage events and daily rollups, but it does not distinguish
  provider-reported usage from local estimates in first-class columns.
- Attempt metadata and IO audit tables can store generation ids, but the runtime
  does not yet reconcile completed attempts against OpenRouter's generation API.

## Current OpenRouter Documentation Inputs

OpenRouter currently documents that every response includes usage accounting
without additional request parameters. The usage object is included in the
complete response for non-streaming requests and the last SSE message for
streaming requests. It includes native-token prompt/completion counts, total
tokens, cost, reasoning-token details, and prompt-cache details when available.

OpenRouter also documents `/api/v1/generation?id=...` as an asynchronous audit
source for generation metadata, including native prompt/completion/reasoning
tokens, cached tokens, provider name, latency, finish reason, and total cost.

Official references:

- OpenRouter Usage Accounting:
  `https://openrouter.ai/docs/cookbook/administration/usage-accounting`
- OpenRouter API reference, completions response and generation stats:
  `https://openrouter.ai/docs/api/reference/overview/`
- OpenRouter Generation API:
  `https://openrouter.ai/docs/api/api-reference/generations/get-generation`

## Target Architecture

### Runtime Attempt Kinds

The workflow should persist and render planner attempts with a server-owned
`planner_stage`:

```text
initial_plan
evidence_review
terminal_decision
```

The planner may echo the stage for audit, but the server must not trust the
model to choose the active stage.

Stage-specific allowed actions:

```text
initial_plan:
  answer_now | needs_clarification | tool_assessment

evidence_review:
  final_answer | needs_clarification | tool_assessment

terminal_decision:
  final_answer | needs_clarification | answer_now
```

`terminal_decision` must never allow `tool_assessment`.

### Planner-Owned Semantic Judgement

The planner schema should gain evidence review fields such as:

```text
planner_stage_echo
tool_activity_text
evidence_judgement
query_revision
evidence_fit_reason
```

Recommended enums:

```text
evidence_judgement:
  not_applicable
  answer_ready
  query_too_broad
  query_mismatch
  weak_match
  needs_refinement
  needs_clarification
  insufficient
  round_limit_reached

query_revision.reason:
  none
  more_specific_user_intent
  remove_wrong_category
  add_missing_constraint
  use_product_synonym
  correct_surface_or_use_case
```

The field `tool_activity_text` should be short, safe, user-visible progress
copy. It must not contain hidden reasoning, chain-of-thought, raw tool names, or
internal schema terms.

### Server-Owned Invariants

The workflow reducer should enforce:

- Maximum three planner attempts per turn.
- Maximum two tool attempts per turn.
- `evidence_review` may request a second tool attempt only with a materially
  different normalized query.
- No exact duplicate query/tool-objective pair can run twice in one turn.
- If the planner asks for a forbidden action, run or synthesize a
  `terminal_decision` attempt when budget remains; otherwise terminate with a
  safe clarification/final-answer path.
- If the provider or workflow deadline is near, skip optional attempts and force
  terminal decision/final answer.
- Terminal turn status cannot be overwritten by late tool progress updates.

### Evidence Semantics

Split evidence status into two concepts:

```text
server_retrieval_status:
  candidates_found
  partial_candidates
  no_candidates
  tool_failed

planner_evidence_judgement:
  answer_ready
  query_too_broad
  query_mismatch
  weak_match
  needs_refinement
  needs_clarification
  insufficient
```

The final answer should require either:

- planner judgement `answer_ready`; or
- terminal decision choosing `final_answer` after cap/deadline with explicit
  limitations.

### Prompt Format

Use XML-style prompt sections with readable nested fields. Keep JSON Schema for
planner and final-answer outputs.

Use English names for machine-facing tags because they align with code,
schemas, metadata keys, and provider audits:

```xml
<workflow_state>
<evidence_packet>
<planner_instruction>
<allowed_next_actions>
```

Keep Spanish for natural language instructions and customer-visible examples:

```xml
<planner_instruction>
  Decide si la evidencia responde a la intencion del usuario. Si la consulta fue
  demasiado amplia o incorrecta, solicita una sola busqueda refinada con una
  consulta materialmente distinta.
</planner_instruction>
```

Current dense style:

```xml
<workflow_state>
{"allowed_next_actions":["answer_now","needs_clarification","tool_assessment","final_answer"],"candidate_count":5,"evidence_status":"sufficient","normalized_query":"limpiador para inodoro eliminar manchas oscuras sarro poceta sucia negra","tool_rounds_used":2}
</workflow_state>
```

Target readable style:

```xml
<workflow_state version="2">
  <planner_stage>evidence_review</planner_stage>
  <allowed_next_actions>
    <action>final_answer</action>
    <action>needs_clarification</action>
    <action>tool_assessment</action>
  </allowed_next_actions>
  <attempt_budget>
    <planner_attempts_used>2</planner_attempts_used>
    <planner_attempts_max>3</planner_attempts_max>
    <tool_attempts_used>1</tool_attempts_used>
    <tool_attempts_max>2</tool_attempts_max>
  </attempt_budget>
  <query_history>
    <query round="1">limpiador para inodoro eliminar manchas oscuras sarro poceta sucia negra</query>
  </query_history>
</workflow_state>

<evidence_packet version="2">
  <server_retrieval_status>candidates_found</server_retrieval_status>
  <requested_query>limpiador para inodoro eliminar manchas oscuras sarro poceta sucia negra</requested_query>
  <counts>
    <retrieved_candidate_count>5</retrieved_candidate_count>
    <usable_match_count>5</usable_match_count>
    <failed_tool_count>0</failed_tool_count>
  </counts>
  <products>
    <product id="product_1">
      <title>Combo limpieza basica</title>
      <description_excerpt>Productos de limpieza para uso general del hogar.</description_excerpt>
      <price_ves>185.00</price_ves>
      <price_usd>5.00</price_usd>
      <availability>available</availability>
      <match_signal>medium</match_signal>
    </product>
  </products>
</evidence_packet>

<planner_instruction>
  Decide si la evidencia responde a la intencion del usuario. Si la consulta fue
  demasiado amplia o incorrecta, solicita una sola busqueda refinada con una
  consulta materialmente distinta. Si no quedan intentos, elige final_answer o
  needs_clarification.
</planner_instruction>
```

## Prerequisites

- Phase 46 OpenRouter dynamic model catalog work is complete or merged enough
  that OpenRouter route selection is stable.
- Staging has at least one validated OpenRouter route that passes planner,
  native tool, and final-answer strict schema gates.
- Existing chat turn, attempt, workflow step, and prompt manifest audit tables
  remain available.
- Tenant isolation, raw prompt privacy, widget token secrecy, and read-only
  e-commerce contract rules remain non-negotiable.

## Non-Goals

- Do not add cart, checkout, order mutation, product mutation, or support
  handoff behavior.
- Do not change the external e-commerce integration contract unless a later
  phase needs new upstream API fields.
- Do not expose hidden reasoning or chain-of-thought to users or admins.
- Do not make XML the persistence source of truth.
- Do not introduce a new agent framework.
- Do not stream planner attempts in Phase 47.
- Do not make the three-attempt cap tenant-configurable in this phase.

## Sprint 1: Baseline, Naming, And Legacy Cleanup Map

**Goal**: Characterize the current planned workflow, choose the final internal
runtime name, and identify unused legacy code before changing behavior.

**Demo/Validation**:

- Existing planned workflow tests still pass.
- A cleanup map lists legacy modules/branches to delete or keep.
- The team can see where `planned_tool_answer` is canonical and where
  `planned_answer` remains only as old-data compatibility.

### Task 1.1: Characterize Current Timeout Loop Regression

- **Location**:
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
- **Description**: Add failing characterization tests for the staging failure
  shape: after-tools planner returns `tool_assessment` despite sufficient
  candidates or exhausted caps.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Test fixture proves current loop risk without live provider calls.
  - Test captures attempt sequence, public status, workflow state, and max cap
    expectations.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`

### Task 1.2: Inventory Legacy Workflow Paths

- **Location**:
  - `lib/chatbot_hub_ve/chat/**`
  - `lib/chatbot_hub_ve/llm/**`
  - `test/chatbot_hub_ve/chat/**`
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Identify unused direct/server-tools/native-tool legacy
  branches, stale workflow names, obsolete tenant settings, and docs that still
  describe removed behavior.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Produce a short implementation note in the PR or docs identifying delete,
    rename, and compatibility items.
  - No deletion happens until characterization tests are in place.
- **Validation**:
  - `rg "planned_tool_answer|planned_answer|direct_answer|server-tools|server_tools|tool_round" lib test docs`

### Task 1.3: Decide Runtime Naming Boundary

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/**`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Define compatibility rules for legacy `planned_answer` and
  `planned_tool_answer`.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Public tenant/widget settings expose `planned_tool_answer`.
  - Existing `planned_answer` DB/config values normalize to `planned_tool_answer`
    during migration or changeset validation.
  - Internal attempt metadata uses `planned_tool_answer`.
  - Docs no longer call `planned_tool_answer` historical if Phase 47 revives it
    as the internal runtime name.
- **Validation**:
  - Focused settings tests.
  - Docs review.

### Task 1.4: Remove Confirmed Unused Legacy Code

- **Location**:
  - Files identified by Task 1.2.
- **Description**: Delete only code paths proven unused by tests and runtime
  settings. Keep backward-compatible normalization for persisted tenant values.
- **Dependencies**: Tasks 1.1-1.3.
- **Acceptance Criteria**:
  - No production runtime references deleted modules/functions.
  - Public settings and persisted values still load safely.
  - Test fixtures no longer rely on removed paths.
- **Validation**:
  - `mix compile --warnings-as-errors`
  - Focused workflow/settings tests.

### Sprint 1 Execution Notes

- `planned_tool_answer` is the canonical active workflow contract.
- `planned_answer` is retained only as an old-data normalization input in
  `Chat.Workflow` and the Phase 47 widget settings migration.
- Active docs, tests, widget defaults, workflow state defaults, runtime profile
  defaults, and validation probes should use `planned_tool_answer`.
- `LegacyDirectWorkflow` is not removed in Sprint 1 because the current stream
  path can still route there when attrs do not resolve to the planned workflow.
  It requires separate characterization before deletion.
- `direct_answer` remains in evaluation/runbook documentation as a comparison
  concept, but it is not exposed by current widget settings.
- Tenant-facing native tool round controls are intentionally left for Sprint 9;
  Sprint 1 only keeps the existing fixed cap behavior visible.

## Sprint 2: Planner Stage Contract V2

**Goal**: Add deterministic planner attempt kinds and richer planner output
schema fields without changing the full workflow loop yet.

**Demo/Validation**:

- Planner prompts explicitly show `initial_plan`, `evidence_review`, or
  `terminal_decision`.
- Planner JSON Schema validates new fields.
- Server metadata records the stage from server state, not model choice.

### Task 2.1: Add Planner Stage Enum

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - related tests
- **Description**: Add server-owned planner stage values and map current initial
  and after-tools planner calls to `initial_plan` and `evidence_review`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Workflow state snapshots include `planner_stage`.
  - Prompt manifests include `planner_stage`.
  - Existing behavior remains otherwise unchanged.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

### Task 2.2: Extend PlannerDecision JSON Schema

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
- **Description**: Add optional/required-by-stage fields:
  `planner_stage_echo`, `tool_activity_text`, `evidence_judgement`,
  `query_revision`, and `evidence_fit_reason`.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Schema remains strict and provider-compatible.
  - `tool_activity_text` is capped and sanitized.
  - `query_revision.revised_query` is required only when
    `evidence_judgement=needs_refinement` or `turn_action=tool_assessment` from
    `evidence_review`.
  - Invalid enum values fail validation.
- **Validation**:
  - Planner decision schema/unit tests.
  - Structured-output probe dry-run if available.

### Task 2.3: Stage-Specific Allowed Action Validation

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
- **Description**: Validate planner output against the server-owned stage.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - `terminal_decision` rejects or normalizes `tool_assessment`.
  - `initial_plan` cannot emit `final_answer` unless the current compatibility
    path explicitly allows it.
  - `evidence_review` can emit `tool_assessment` only when server budget allows
    another tool attempt.
- **Validation**:
  - Focused planned workflow tests.

### Task 2.4: Record Safe Tool Activity Text

- **Location**:
  - `lib/chatbot_hub_ve/chat/workflow_step_store.ex`
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - widget/public response metadata path
  - related tests
- **Description**: Persist and expose short planner-generated progress text as
  safe workflow metadata.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Text is redacted, capped, and stored with the planner attempt/step.
  - Text is not treated as an assistant message.
  - Text is available to widget state as transient progress metadata when tools
    run.
- **Validation**:
  - Workflow step store tests.
  - Widget API/stream metadata tests.

## Sprint 3: Evidence Packet V2 And Query Fitness Signals

**Goal**: Give `evidence_review` enough compact product and query context to
judge whether RAG results match the user's intent.

**Demo/Validation**:

- Evidence packets include server retrieval status, executed queries, compact
  products, description excerpts, VES/USD price fields, and match signals.
- Product evidence remains bounded and token-efficient.
- Existing final-answer grounding still works.

### Task 3.1: Split Retrieval Status From Planner Judgement

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `test/chatbot_hub_ve/chat/evidence_builder_test.exs`
  - `test/chatbot_hub_ve/chat/evidence_contract_test.exs`
- **Description**: Add `server_retrieval_status` while preserving
  `evidence_status` for backward compatibility during the migration window.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - `server_retrieval_status=candidates_found` does not imply final answer is
    ready.
  - Existing consumers of `evidence_status` continue working until updated.
  - Limitations explain no candidates, weak match, price ambiguity, and tool
    failures.
- **Validation**:
  - Evidence builder and contract tests.

### Task 3.2: Add Product Description And Normalized Prices

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `lib/chatbot_hub_ve/rag/citation.ex`
  - `lib/chatbot_hub_ve/catalog/product_document.ex`
  - tests
- **Description**: Add bounded `description_excerpt`, `price_ves`, and
  `price_usd` fields to planner-facing evidence when available from catalog or
  live facts.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Product title is capped.
  - Description excerpt is capped to 160-240 characters.
  - VES and USD fields are explicit and omitted when unknown.
  - Existing `price`, `reference_price`, and comparable price fields remain for
    compatibility until final-answer presentation is updated.
- **Validation**:
  - Evidence contract tests with products that have VES, USD, both, and neither.

### Task 3.3: Add Query History And Material Difference Signals

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/tool_chain_summary.ex`
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `test/chatbot_hub_ve/chat/runtime/tool_chain_summary_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`
- **Description**: Track executed normalized queries and add deterministic
  helpers for exact duplicate and material-difference checks.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Exact duplicate queries are rejected.
  - Minor whitespace/case/punctuation changes are not material.
  - A materially different query must add/remove meaningful product/use-case
    terms or constraints.
  - The rule is conservative and testable without LLM calls.
- **Validation**:
  - Unit tests for Spanish query examples, including the poceta/manchas/sarro
    staging case.

### Task 3.4: Add Evidence Review Prompt View

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Render a compact evidence-review prompt view containing only
  workflow state, query history, retrieval status, limitations, and bounded
  product evidence.
- **Dependencies**: Tasks 3.1-3.3.
- **Acceptance Criteria**:
  - `evidence_review` sees product title, description excerpt, prices, and match
    signals.
  - It does not receive unrelated prior topics, full transcript, raw tool
    payloads, or long memory.
  - Prompt manifest token estimates stay within the target budget.
- **Validation**:
  - Prompt builder tests asserting included and excluded layers.

## Sprint 4: Active Workflow Reducer And Bounded Planner Loop

**Goal**: Make `WorkflowState` an active reducer that coordinates planner-owned
semantic decisions with server-owned caps and invariants.

**Demo/Validation**:

- Happy path completes with `initial_plan -> tools -> evidence_review ->
  final_answer`.
- Refined path completes with one revised query and no loop.
- Cap path completes with `terminal_decision` and no extra tools.
- Late progress cannot overwrite terminal status.

### Task 4.1: Add Planner Attempt Budget Reducer

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - `test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs`
- **Description**: Track planner attempts used/max, tool attempts used/max,
  next required planner stage, and terminal state.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Max planner attempts defaults to 3.
  - Max tool attempts defaults to 2.
  - `terminal_decision` is selected when no more tool attempts are legal or when
    the planner asks for an illegal tool action.
  - State snapshots are compact and safe.
- **Validation**:
  - Workflow state reducer tests.

### Task 4.2: Enforce Evidence Review Tool Retry Rules

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - related tests
- **Description**: Allow a second tool attempt only from `evidence_review` with
  a materially different revised query and remaining budget.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Same query cannot rerun.
  - Same query with cosmetic edits cannot rerun.
  - Revised query can run once when materially different.
  - Repeated illegal `tool_assessment` routes to `terminal_decision`.
- **Validation**:
  - Planned workflow tests covering all branches.

### Task 4.3: Add Terminal Decision Phase

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - tests
- **Description**: Add a terminal planner call used when the workflow needs the
  planner to decide final answer versus clarification under exhausted caps or
  deadline pressure.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - `terminal_decision` prompt forbids tools.
  - It receives only compact evidence and limitations.
  - It can choose `final_answer`, `needs_clarification`, or `answer_now`.
  - It never loops back to tools.
- **Validation**:
  - Planned workflow and prompt builder tests.

### Task 4.4: Harden Turn Lifecycle Terminal Status

- **Location**:
  - `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - workflow progress/update call sites
  - tests
- **Description**: Prevent late workflow/tool progress from overwriting terminal
  failed/completed public statuses.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Backend deadline failure remains visibly failed.
  - Late tool progress cannot set public status back to `tool_running`.
  - Tests cover terminal guard behavior.
- **Validation**:
  - Turn lifecycle tests.

## Sprint 5: Prompt Policy XML Convention Cleanup

**Goal**: Normalize the prompt policy blocks introduced by Sprint 4 so XML is
used as the structural format, Markdown-style bullets are not embedded inside
XML sections, machine/audit tag names stay stable, and stage-specific rules are
not repeated more than needed.

**Demo/Validation**:

- Planner stage, evidence review, and terminal decision policies render as
  XML-style policy sections with explicit rule children or plain XML text, not
  Markdown bullet lists.
- Machine contract tag names remain aligned with JSON schema/runtime stage
  names such as `evidence_review` and `terminal_decision`.
- Policy text remains Spanish and user-facing output remains unaffected.
- Terminal decision prompts include terminal context only, while evidence review
  prompts include evidence-review context only.

### Task 5.1: Replace Markdown Bullets Inside XML Policies

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Replace `-` prefixed policy lines inside XML sections with
  XML-native rule children or newline-separated XML text.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - `terminal_decision_policy` and `evidence_review_policy` contain no
    Markdown-style bullets.
  - Policy blocks remain readable in manifests and attempt layer audits.
  - Prompt text remains deterministic.
- **Validation**:
  - Prompt builder tests.

### Task 5.2: Clarify Prompt Tag Language Convention

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Keep machine/audit tag names in English snake_case when they
  mirror schema/runtime fields, while keeping policy rule text in Spanish.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Stage tags continue to match `planner_stage`, `evidence_review`, and
    `terminal_decision` contract names.
  - Spanish natural-language policy text does not invent translated schema
    fields.
  - Tests document the convention through expected prompt fragments.
- **Validation**:
  - Prompt builder tests.

### Task 5.3: De-Duplicate Stage And Context Policy Rules

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Keep hard action constraints in the planner stage policy and
  reserve evidence/terminal context policies for interpreting compact evidence,
  limitations, and contract-critical keys.
- **Dependencies**: Tasks 5.1-5.2.
- **Acceptance Criteria**:
  - `terminal_decision` still forbids tools via the stage policy.
  - `terminal_decision_context` does not also include an evidence-review retry
    policy.
  - `evidence_review_context` does not include terminal-only instructions.
  - Only contract-critical keys are named in policy text.
- **Validation**:
  - Prompt builder tests.

## Sprint 6: Full System Prompt XML Normalization

**Goal**: Normalize all system-prompt context layers to XML-native prompt
sections instead of XML-wrapped JSON or Markdown-style bullets, while keeping
JSON Schema for model outputs and internal validation.

**Demo/Validation**:

- Fixed deterministic system contracts keep Spanish semantic XML tags and
  Spanish rule text.
- Runtime/schema-driven dynamic layers use stable English snake_case field tags
  where they mirror internal contracts; natural-language text remains Spanish.
- Prompt manifests remain structured and safe.
- No system prompt layer generated by chat prompt builders uses
  `#{json_payload(...)}` or Markdown-style policy bullets for model context.

### Task 6.1: Add Safe XML Prompt Renderer

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_xml.ex`
  - `test/chatbot_hub_ve/chat/prompt_xml_test.exs`
- **Description**: Add a small renderer for trusted prompt maps/lists/rules that
  escapes text, omits empty values, renders deterministic output, and supports
  explicit list item tags for readable audit sections.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Text is XML-escaped.
  - Empty fields are omitted consistently.
  - Nested maps/lists render deterministically.
  - Renderer is not used for unbounded raw provider data.
- **Validation**:
  - Unit tests for escaping, list item tags, nested maps, booleans/numbers, and
    deterministic ordering.

### Task 6.2: Convert PromptBuilder System Layers

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Convert planner stage context, planner state, compact
  summary, tool summaries, planner decisions, tool state, product anchors, and
  recent transcript layers from JSON payloads to XML-native sections.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Planner outputs still use JSON Schema.
  - Internal state remains maps/JSONB.
  - Prompt contracts still avoid exposing tool names or hidden state to users.
  - PromptBuilder no longer owns a local `json_payload/1` helper.
- **Validation**:
  - Prompt builder tests.
  - Existing strict schema/probe request tests where applicable.

### Task 6.3: Convert Evidence, Memory, Recall, RAG, And Workflow State Layers

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/context_recall.ex`
  - `lib/chatbot_hub_ve/rag/context.ex`
  - `lib/chatbot_hub_ve/chat/runtime/workflow_state.ex`
  - related tests
- **Description**: Convert the remaining system-prompt helpers that feed chat
  prompts from XML-wrapped JSON to XML-native sections, preserving budgets and
  compactness.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Evidence products still include bounded title, description, and VES/USD
    price context where available.
  - Memory, recall, compaction source, RAG context, and workflow state remain
    budgeted and redacted.
  - Workflow state tests assert XML field tags instead of JSON substrings.
- **Validation**:
  - Evidence, memory, summary prompt, workflow state, and planned workflow
    tests.

### Task 6.4: Lock Prompt XML Convention With Tests

- **Location**:
  - prompt builder/evidence/memory/summary tests
  - `docs/archive/phase-47-planned-tool-answer-evidence-review-and-xml-audit-plan.md`
- **Description**: Add assertions that remaining system-prompt context layers do
  not contain JSON object syntax or Markdown bullets inside policy/task blocks,
  and document the tag-language convention.
- **Dependencies**: Tasks 6.2-6.3.
- **Acceptance Criteria**:
  - Focused tests fail if a converted layer reintroduces XML-wrapped JSON.
  - Human-readable Spanish prompt text remains unchanged except where bullet
    structure becomes XML-native.
  - The plan records that admin pretty rendering is a follow-up Sprint.
- **Validation**:
  - Focused prompt tests.
  - `mix precommit`.

## Sprint 7: Admin Audit XML UX

**Goal**: Improve the attempt layer UI shown in the screenshot now that prompt
sections render as XML-native text.

**Demo/Validation**:

- Admin attempt layer view displays readable XML sections with syntax treatment,
  indentation/wrapping, token counts, and copy controls.
- Existing JSON payloads that are still legitimate provider/internal artifacts
  are detected and pretty-printed.
- Raw secrets, raw prompts outside safe manifests, and tokens are not exposed.

### Task 7.1: Pretty Admin Attempt Layer Views

- **Location**:
  - Admin LiveView/template files for LLM attempts and prompt layers
  - `assets/js` or LiveView hooks only if existing UI needs client behavior
  - related LiveView tests
- **Description**: Improve prompt layer readability for XML sections, long
  lines, wrapping, collapsible blocks, copy actions, and token counts.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - XML prompt sections are readable without horizontal scrolling for normal
    widths.
  - Long lines wrap or collapse safely.
  - JSON payloads are pretty-printed when still present.
  - UI remains usable on admin desktop and narrow layouts.
- **Validation**:
  - Focused LiveView/component tests.
  - Browser QA smoke with `token-efficient-web-qa`.

### Task 7.2: Add Audit Contract Versioning If Needed

- **Location**:
  - prompt manifest/audit schema modules
  - `priv/repo/migrations/*phase47*_attempt_contract_version*.exs` if needed
  - tests
- **Description**: Add optional contract version fields for prompt/evidence
  manifests if current metadata cannot reliably distinguish old XML-wrapped JSON
  from XML-native audit shapes.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Existing attempts remain readable.
  - New attempts show `prompt_contract_version` or equivalent only if it improves
    audit behavior.
  - No external e-commerce integration contract change is required.
- **Validation**:
  - Migration review if a migration is needed.
  - Backward compatibility tests for old attempt metadata.

## Sprint 8: Widget Tool Activity UX

**Goal**: Surface planner-generated tool activity text in the widget as a safe
progress state, not a permanent assistant message.

**Demo/Validation**:

- When the planner requests tools, the widget can show a short progress line
  such as "Voy a buscar productos para limpiar manchas fuertes dentro de la
  poceta y revisar precios disponibles."
- The final transcript does not store this as a normal assistant message.
- Error/retry states remain clear.

### Task 8.1: Add Public Progress Metadata To Turn API/SSE

- **Location**:
  - widget chat API/SSE modules
  - `lib/chatbot_hub_ve/chat/workflow_step_store.ex`
  - tests
- **Description**: Include sanitized `tool_activity_text` in existing turn
  progress events or response metadata.
- **Dependencies**: Sprint 2 and Sprint 4.
- **Acceptance Criteria**:
  - Widget clients receive progress text only for the active turn.
  - Text is absent when planner did not request tools.
  - Text is redacted and capped.
- **Validation**:
  - API/SSE tests.

### Task 8.2: Render Transient Widget Progress State

- **Location**:
  - widget JS/TS files under `assets` or widget-specific source
  - widget tests
- **Description**: Render the progress text in the existing tool/running state
  area rather than adding a permanent chat bubble.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Progress text clears when final answer, clarification, failure, or
    cancellation arrives.
  - No layout shift breaks mobile widget use.
  - Widget teardown cleans any timers/listeners touched.
- **Validation**:
  - Widget unit/characterization tests.
  - Browser QA smoke.

### Task 8.3: Add Fallback Copy

- **Location**:
  - widget UI modules
  - prompt/planner fallback handling
- **Description**: Provide deterministic fallback progress copy when the planner
  omits or fails validation for `tool_activity_text`.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - Missing/invalid text does not block tool execution.
  - Fallback copy is generic and does not imply unavailable actions.
- **Validation**:
  - Widget tests.

## Sprint 9: Tenant Settings Cleanup And Documentation

**Goal**: Remove tenant-facing workflow controls that no longer apply and update
operator docs for the fixed three-planner-attempt runtime.

**Demo/Validation**:

- Tenant/admin settings no longer expose native tool round cap controls.
- Docs explain what happens at caps.
- Staging runbook has compact Phase 47 QA commands and expected audit shape.

### Task 9.1: Remove Tenant Tool Round Form Control

- **Location**:
  - tenant/widget settings LiveViews/templates
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - settings tests
- **Description**: Remove the tenant-facing control for tool round count while
  preserving safe load of old stored values.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - UI no longer displays round cap control.
  - Backend ignores or normalizes old values to the fixed Phase 47 cap.
  - No tenant can increase attempts beyond the fixed workflow budget.
- **Validation**:
  - Settings LiveView tests.
  - Widget settings changeset tests.

### Task 9.2: Document Cap Behavior

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Document the fixed cap behavior:
  after `initial_plan`, one or two tool attempts, and `terminal_decision`, the
  workflow must answer with limitations or ask the minimum useful clarification.
- **Dependencies**: Task 9.1.
- **Acceptance Criteria**:
  - Operators understand that reaching cap is not an error by itself.
  - Timeout triage distinguishes provider slowness from intentional terminal
    decisions.
  - Docs include expected workflow step names and prompt layer names.
- **Validation**:
  - Docs review.

### Task 9.3: Add Phase 47 Staging QA Checklist

- **Location**:
  - `docs/deployment/staging-runbook.md`
- **Description**: Add staging cases for happy path, false-positive RAG
  sufficiency, refined query, cap reached, clarification, and admin audit UI.
- **Dependencies**: Sprint 8.
- **Acceptance Criteria**:
  - Checklist references safe public ids and avoids raw transcript dumps.
  - QA can verify prompt contract version, planner stages, evidence review, and
    final status.
- **Validation**:
  - Dry-run or staging runbook review.

## Sprint 10: Evaluation, Cost Guardrails, And Rollout

**Goal**: Prove the new workflow improves answer quality and avoids loops
without uncontrolled token growth.

**Demo/Validation**:

- Local/fake evaluation covers the false-positive `sufficient` case.
- Prompt manifest token reports show bounded evidence-review context.
- Live staging QA passes with no planner/tool timeout loops.

### Task 10.1: Add Evaluation Cases For Query Fitness

- **Location**:
  - existing evaluation runner/corpora modules
  - tests or fixtures under `test/`
- **Description**: Add cases where RAG returns five products but they are broad,
  wrong category, or missing the user's actual use case.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Evaluation expects `evidence_review` to refine or clarify instead of blindly
    answering.
  - Cases include the poceta/manchas/sarro scenario.
- **Validation**:
  - Evaluation dry-run.

### Task 10.2: Add Prompt Cost Assertions

- **Location**:
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - prompt manifest tests
- **Description**: Assert evidence-review and final-answer prompt layers stay
  under agreed character/token budgets.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Evidence review sends top 3 products by default, top 5 only when comparison
    or close scores justify it.
  - Description excerpts are capped.
  - Tool orchestrator still excludes full transcript.
- **Validation**:
  - Prompt budget tests.

### Task 10.3: Add Live Route Validation Coverage

- **Location**:
  - OpenRouter validation report/probe modules
  - staging runbook
- **Description**: Extend the real workflow gate to prove candidate routes can
  handle the Phase 47 planner schema and evidence-review stage.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Model validation checks strict schema compatibility for new planner fields.
  - Real workflow gate can exercise `initial_plan -> tools -> evidence_review ->
    final_answer`.
  - Native-tool route validation remains capped.
- **Validation**:
  - Dry-run validation.
  - Optional paid staging probe with configured max live attempts.

### Task 10.4: Rollout And Monitoring

- **Location**:
  - telemetry/metrics modules
  - staging runbook
  - deployment docs
- **Description**: Add metrics and rollout checks for planner attempt counts,
  evidence judgements, refined query rate, terminal decisions, timeouts, and
  prompt token cost.
- **Dependencies**: Tasks 11.1-11.3.
- **Acceptance Criteria**:
  - Staging can compare pre/post timeout rate.
  - Audit can show when terminal decision was forced by cap/deadline.
  - No raw prompts, raw user messages, provider bodies, or secrets are logged.
- **Validation**:
  - Telemetry tests where applicable.
  - Staging smoke.

## Sprint 11: Provider Usage Source Of Truth And Economics Reconciliation

**Goal**: Make completed attempt token/cost analytics trustworthy by separating
provider-reported usage from local preflight estimates and reconciling
OpenRouter generation stats where useful.

**Demo/Validation**:

- Admin attempt views show whether usage came from OpenRouter response usage,
  OpenRouter generation reconciliation, local estimate, or missing data.
- Usage events and daily rollups preserve provider-reported token and cost
  fields without raw prompts or provider bodies.
- Economics calculations can choose provider actual cost for historical audit
  and local scenario pricing for forward-looking planning.

### Task 11.1: Normalize Full OpenRouter Usage Object

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/stream_parser.ex`
  - `lib/chatbot_hub_ve/llm/usage.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router_test.exs`
  - `test/chatbot_hub_ve/llm/providers/open_router/stream_parser_test.exs`
- **Description**: Parse and preserve safe usage details from OpenRouter's
  `usage` object, including prompt/completion/total tokens, provider-reported
  cost, reasoning tokens, cached tokens, cache-write tokens, and audio/media
  token fields when present.
- **Dependencies**: Sprint 1 or can run in parallel with Sprints 2-3.
- **Acceptance Criteria**:
  - `input_tokens` and `output_tokens` still populate existing attempt columns.
  - Usage metadata records `usage_source=openrouter_response`.
  - Metadata includes safe details such as `provider_usage_total_tokens`,
    `provider_usage_cost`, `reasoning_tokens`, `cached_tokens`, and
    `cache_write_tokens`.
  - Missing usage is explicit as `usage_source=missing_provider_usage`, not
    silently indistinguishable from a true zero-token response.
- **Validation**:
  - OpenRouter provider tests for non-streaming and streaming responses.

### Task 11.2: Add Attempt-Time Provider Cost Fields Or Metadata Contract

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempt.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/usage/event.ex`
  - `priv/repo/migrations/*phase47*_provider_usage_cost*.exs` if first-class
    columns are chosen
  - tests
- **Description**: Decide whether provider-reported cost belongs in first-class
  columns or a strict metadata contract. Keep `estimated_cost_micros` as the
  local pricing/scenario estimate and add provider actual cost separately.
- **Dependencies**: Task 11.1.
- **Acceptance Criteria**:
  - Historical audit can distinguish local estimated cost from OpenRouter
    reported charge.
  - Cost units are explicit because OpenRouter reports usage/cost in its billing
    units.
  - Daily rollups can aggregate provider actual cost if first-class columns are
    added, or admin economics can read the strict metadata if columns are not
    added.
  - Failed attempts with provider usage preserve token counts and provider cost
    when OpenRouter includes usage in an error/partial response.
- **Validation**:
  - Attempt, usage event, and rollup tests.
  - Migration review for nullable additive columns.

### Task 11.3: Add OpenRouter Generation Reconciliation Client

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/generation_client.ex`
  - `lib/chatbot_hub_ve/workers/open_router_generation_reconciliation_worker.ex`
  - tests
- **Description**: Add a small Req client and Oban worker that can fetch
  `/api/v1/generation?id=...` for attempts with a provider generation/body id.
- **Dependencies**: Task 11.2.
- **Acceptance Criteria**:
  - Worker is tenant-scoped and idempotent.
  - It stores only safe accounting metadata: native prompt/completion/reasoning
    tokens, cached tokens, total cost, provider name, finish reason, latency,
    and reconciliation timestamp.
  - It never stores raw prompt/completion content or authorization headers.
  - It skips fake/local providers and attempts without generation ids.
- **Validation**:
  - Bypass tests for success, 401/402/404/429/5xx, timeout, invalid payload, and
    idempotent retry.

### Task 11.4: Reconcile Usage Analytics And Economics UI

- **Location**:
  - `lib/chatbot_hub_ve/usage.ex`
  - `lib/chatbot_hub_ve/usage/economics_calculator.ex`
  - admin usage/economics LiveViews
  - admin LLM attempt views
  - tests
- **Description**: Teach analytics to show provider actual usage separately
  from local estimates and scenario pricing.
- **Dependencies**: Tasks 10.1-10.3.
- **Acceptance Criteria**:
  - Admin can see provider-reported token/cost source per attempt.
  - Economics screens distinguish historical provider actual cost from
    forward-looking pricing scenarios.
  - Existing budget preflight still uses local estimates before a request is
    sent.
  - Usage rollups do not double-count local estimate and provider actual cost.
- **Validation**:
  - Usage/economics tests.
  - Admin LiveView tests.
  - Browser QA smoke for changed admin screens.

## Testing Strategy

- Run focused tests at each sprint boundary before broader checks.
- Characterization first, then reducer/schema changes, then UI changes.
- Use fake providers for most workflow tests.
- Use Bypass only for provider/client boundaries if needed.
- Use live OpenRouter only for opt-in staging validation with strict max attempt
  caps.
- Run browser QA only for admin attempt UI and widget progress UX changes.
- Final implementation validation should include:

```bash
mix test test/chatbot_hub_ve/chat/planner_decision_test.exs
mix test test/chatbot_hub_ve/chat/evidence_builder_test.exs
mix test test/chatbot_hub_ve/chat/evidence_contract_test.exs
mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs
mix test test/chatbot_hub_ve/chat/runtime/workflow_state_test.exs
mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs
mix precommit
```

For UI work, also run the project browser QA gate described in `AGENTS.md`.

## Potential Risks And Gotchas

- **Planner schema grows too large**: keep new fields enum-heavy, short, and
  stage-scoped. Avoid free-form rationales except capped user-safe text.
- **Evidence packet token cost grows**: send top 3 products by default, cap
  descriptions, omit unknown fields, and send top 5 only for comparisons or
  close scores.
- **XML prompt rendering can be unsafe if handwritten**: generate XML through a
  small escaping renderer from canonical maps.
- **Planner still asks for tools at cap**: route to `terminal_decision` if
  planner budget remains; otherwise produce safe terminal failure/clarification
  without starting another tool attempt.
- **Material-difference detection can be too strict**: start conservative and
  prefer terminal clarification over repeated broad search.
- **Progress text could look like an assistant message**: render it as transient
  status only and exclude it from permanent transcript memory.
- **Old attempt audit rows may render poorly after UI changes**: detect contract
  version and keep fallback JSON rendering.
- **Renaming workflow contracts can break tenant settings**: keep an old-data
  `planned_answer` normalization shim until all persisted settings are migrated
  and old deployed workers are gone.
- **Removing legacy code can hide still-used paths**: require characterization
  and compile/test proof before deletion.
- **E-commerce contract confusion**: this phase changes internal evidence and
  prompt contracts only. The external read-only e-commerce integration contract
  should remain unchanged unless new upstream data is required.

## Rollback Plan

- Keep an old-data `planned_answer` normalization shim during rollout, but do
  not expose `planned_answer` as an active public setting.
- Gate `planned_tool_answer` runtime behavior behind a config or runtime feature
  flag until staging passes.
- If Phase 47 schema fails live providers, roll back to the prior planner schema
  and disable evidence-review V2 fields while keeping harmless audit UI changes.
- If XML prompt rendering increases provider failures, switch prompt renderers
  back to existing XML-wrapped JSON sections using the prompt contract version.
- If widget progress UX causes regressions, stop emitting/rendering
  `tool_activity_text`; workflow execution can continue without it.
- Database migrations should add optional fields first. Avoid destructive
  removals until old attempts/settings are proven readable after deploy.
