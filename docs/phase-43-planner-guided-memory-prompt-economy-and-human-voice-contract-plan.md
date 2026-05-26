# Phase 43: Planner-Guided Memory, Prompt Economy, And Human Voice Contract

**Generated**: 2026-05-26
**Estimated Complexity**: Medium
**Status**: In Progress

## Overview

Phase 43 improves the current Phase 42 OpenRouter workflow without changing its
core duty-separated architecture.

The goal is to make the chatbot more human-like, auditable, and token-efficient
by:

1. Making transcript windows deterministic per workflow phase.
2. Moving semantic memory fields to planner-guided structured output.
3. Keeping backend-owned evidence fields server-side and validated.
4. Slimming duplicated planner/tool-orchestrator prompt rules.
5. Adding a compact global human voice contract to visible-answer phases only.

This phase does not add another LLM attempt. The planner may emit optional
memory hints inside its existing strict structured output. If the planner does
not provide semantic memory hints, those semantic fields remain blank until a
future planner turn fills them. The backend should not retry only to fill
memory.

## Confirmed Product Decisions

- Phase 43 is active because Phase 42 is complete and archived.
- Estimated complexity is Medium, not Hard.
- Keep the Phase 42 workflow shape:
  `planner -> answer_now|needs_clarification|tool_orchestrator -> planner_after_tools -> final_answer`.
- Keep OpenRouter as the reference path for QA.
- Do not add extra LLM attempts for memory.
- Let the planner propose semantic memory fields from intelligence/context.
- Do not use deterministic backend fallback for planner-owned semantic memory
  fields. If the planner omits them, keep them blank.
- Backend remains the source of truth for evidence-derived memory:
  product IDs, prices, stock, availability, negative catalog facts, selected
  cards, and tool-backed product context.
- Use deterministic, auditable transcript windows instead of only character
  budget behavior.
- Do not make transcript windows tenant-configurable in this phase.
- Slim `@tool_orchestrator_prompt` so it is not a duplicate planner.
- Add a compact global human-like voice contract, merged with tenant expertise,
  only where visible text can be produced:
  planner `answer_now`, planner `needs_clarification`, and `final_answer`.
- Do not add the human voice contract to `tool_orchestrator`.
- Run a four-turn OpenRouter real widget QA after local tests and staging
  deploy.
- Keep `assistant_turn_plan` compact. The planner decides `turn_action`,
  `catalog_intent`, `normalized_query`, visible `answer_text` when applicable,
  and planner-owned `memory_patch` only.
- Do not let planner structured output own tool arguments, price filters,
  ranking strategy, required evidence, or final-answer reasoning effort.
- Tool argument fields such as price/ranking belong only to native tool JSON
  schemas and `tools + tool_choice:auto` provider requests.
- Final-answer reasoning effort comes from tenant settings, not a fixed planner
  enum.
- Remove `ChatbotHubVe.Chat.OrchestrationDecision` and related probe/test
  paths instead of preserving legacy planner/tool schemas.
- Do not mention concrete tool names in the tool-orchestrator prompt; the model
  should choose from the provider `tools` array.

## Target Architecture

### Workflow Context Windows

Use fixed message-count windows, then keep existing hard token caps as safety
limits.

| Phase | Transcript Window | Other Context |
|---|---:|---|
| `planner` | Latest user message plus last 3 redacted transcript messages, excluding duplicate latest user. | Compact summary, planner-owned semantic memory, backend-owned evidence memory, active product references when needed. |
| `tool_orchestrator` | Latest user message only. | Compact planner state, minimal active product references, native tool schemas, previous tool result only when continuing a tool round. |
| `planner_after_tools` | Latest user message plus last 3 redacted transcript messages. | Compact summary, memory, prior planner state, compact tool state/conclusion. |
| `final_answer` | Latest user message plus last 6 redacted transcript messages. | Compact summary, memory, catalog evidence, tool-chain summary, final-answer contract, tenant expertise. |
| `final_answer_tool_result` | Latest user message only. | Minimal tool result evidence and final-answer schema contract. |

The message-count windows should be applied before character/token trimming.
The existing prompt hard caps should remain as a final safety layer.

### Memory Ownership

Planner-owned semantic memory fields:

- `active_intent`
- `known_constraints`
- `unresolved_question`
- `preference_hints`
- `followup_reference`
- `conversation_goal`
- `language_or_tone_hint`

Backend-owned evidence memory fields:

- `products_discussed`
- `active_product_context`
- `prior_product_context`
- `negative_catalog_findings`
- selected product/card IDs
- prices, currencies, stock, availability, live facts
- retrieval trace facts and tool-result counts

Planner-owned fields should be persisted only after backend validation:

- enforce length limits;
- enforce allowlisted field names;
- strip internal prompt/schema/tool wording;
- preserve tenant scoping;
- store source metadata such as `source: "planner_memory_patch"`;
- do not persist raw provider prompts or unredacted customer messages.

### Prompt Duty Boundaries

`@planner_prompt` owns:

- route decision;
- answer-now vs clarification vs tool assessment vs final answer;
- language understanding;
- semantic memory patch suggestions;
- product evidence requirements;
- when a visible clarification is justified.

`@tool_orchestrator_prompt` owns only:

- native tool-call duty;
- `search_catalog` argument construction;
- numeric price filter safety;
- vague price/ranking handling;
- read-only tool boundary;
- what to do when tool calls are needed vs no useful tool call exists.

`@system_prompt` for final answer owns:

- visible answer quality;
- product-card selection;
- evidence-grounded wording;
- compact human-like voice behavior;
- no internal terms.

## Sprint 1: Plan, Roadmap, And Characterization

**Goal**: Keep the roadmap consistent and capture current behavior before prompt
and memory changes.

**Demo/Validation**:

- Phase 43 plan exists under `docs/`.
- Roadmap marks Phase 43 active.
- Focused tests document current transcript, prompt, and memory behavior.

### Task 1.1: Add Phase 43 Plan And Roadmap Entry

- **Location**:
  - `docs/phase-43-planner-guided-memory-prompt-economy-and-human-voice-contract-plan.md`
  - `docs/next-integration-roadmap.md`
- **Description**: Add this active implementation plan and a concise roadmap
  entry that points to it.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Roadmap marks Phase 42 complete and Phase 43 active.
  - Phase 43 scope, non-goals, sprints, tests, risks, and rollback are explicit.
- **Validation**:
  - Documentation review.

### Task 1.2: Characterize Current Phase Prompt Inputs

- **Location**:
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
- **Description**: Add or update tests that make the current prompt layers and
  transcript behavior visible before changing the windows.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Tests can identify the transcript message count included in planner,
    tool-orchestrator, planner-after-tools, and final-answer prompts.
  - Tests cover both short sessions and sessions with compact summaries.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`

### Task 1.3: Characterize Current Memory Persistence

- **Location**:
  - `test/chatbot_hub_ve/chat/memory_test.exs`
  - `test/chatbot_hub_ve/chat/memory_coordinator_test.exs`
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `lib/chatbot_hub_ve/chat/memory_coordinator.ex`
- **Description**: Add tests describing which memory fields are currently
  deterministic and which fields should become planner-owned in this phase.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Tests name the semantic fields that should no longer be filled by
    deterministic fallback.
  - Tests distinguish semantic memory from backend-owned evidence memory.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/memory_test.exs`
  - `mix test test/chatbot_hub_ve/chat/memory_coordinator_test.exs`

## Sprint 2: Deterministic Transcript Windows

**Goal**: Make context windows predictable and auditable per workflow phase.

**Demo/Validation**:

- Prompt manifests show explicit per-phase transcript counts.
- Admin attempt audit reflects bounded message counts.
- Existing hard token caps still protect the prompt.

### Task 2.1: Add Prompt Window Policy Module

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_window_policy.ex`
  - `test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`
- **Description**: Introduce a small policy module that selects bounded recent
  messages by workflow phase before character trimming.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `planner` returns at most 3 prior transcript messages plus latest user.
  - `tool_orchestrator` returns latest user only.
  - `planner_after_tools` returns at most 3 prior transcript messages plus
    latest user.
  - `final_answer` returns at most 6 prior transcript messages plus latest user.
  - `final_answer_tool_result` returns latest user only.
  - System, summary, memory, and evidence layers are not counted as transcript
    messages.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`

### Task 2.2: Apply Windows In PromptBuilder

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - related prompt-builder tests
- **Description**: Use `PromptWindowPolicy` before existing
  `build_context_messages/3` trimming for planner, planner-after-tools,
  tool-orchestrator, and final-answer prompts.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Message-count limits are deterministic.
  - Character/token trimming still applies after the window is selected.
  - Context manifests report the bounded transcript messages, not the raw full
    session list.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`

### Task 2.3: Audit Window Metadata

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_manifest.ex`
  - admin attempt detail LiveView/templates if metadata is rendered there
  - prompt manifest tests
- **Description**: Add compact metadata showing prompt kind, transcript window
  policy, selected message count, and selected sequence range.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Admin prompt manifests make it obvious why only N transcript messages were
    included.
  - No raw sensitive content is exposed beyond existing sanitized prompt audit
    behavior.
- **Validation**:
  - Focused prompt manifest/admin tests.

## Sprint 3: Planner-Guided Semantic Memory

**Goal**: Let the planner fill semantic memory intelligently without adding a
new model attempt.

**Demo/Validation**:

- Planner schema includes an optional validated memory patch.
- Semantic memory fields are blank when the planner omits them.
- Backend-owned evidence memory still comes only from validated evidence.

### Task 3.1: Extend Planner Structured Contract With Memory Patch

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - planner structured-output contract module/tests
  - `lib/chatbot_hub_ve/chat/orchestration_decision.ex` only if shared schema
    helpers are used
- **Description**: Add optional planner output for semantic memory hints.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Schema fields have clear descriptions.
  - Memory patch is optional and does not affect turn routing when absent.
  - Missing memory patch does not fail the planner contract.
  - Invalid memory patch fields are rejected or ignored with audit diagnostics.
- **Validation**:
  - Planner contract tests.
  - Schema-description coverage tests.

### Task 3.2: Add Memory Patch Validation And Sanitization

- **Location**:
  - `lib/chatbot_hub_ve/chat/memory_patch.ex`
  - `test/chatbot_hub_ve/chat/memory_patch_test.exs`
- **Description**: Add a pure validation module for planner-owned memory fields.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Only allowlisted semantic fields are accepted.
  - Values are redacted/sanitized and length-bounded.
  - Internal terms such as JSON, XML, tools, schema, provider, prompt, or
    evidence layer names are stripped or rejected.
  - Product IDs, prices, stock, availability, and negative catalog facts are not
    accepted from planner memory patches.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/memory_patch_test.exs`

### Task 3.3: Persist Planner-Owned Semantic Memory

- **Location**:
  - `lib/chatbot_hub_ve/chat/memory_coordinator.ex`
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - memory coordinator tests
- **Description**: Apply validated planner memory patches after a completed
  turn, while preserving backend-owned evidence memory from existing trusted
  sources.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Planner-owned semantic fields are updated only from validated planner patch.
  - If planner patch is missing, semantic fields remain blank or unchanged
    according to explicit merge policy.
  - Backend-owned product/evidence fields continue to update from validated
    grounding/tool evidence.
  - No retry happens only because memory patch is absent.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/memory_coordinator_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`

### Task 3.4: Update Memory Prompt Payload

- **Location**:
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - prompt-builder tests
- **Description**: Render planner-owned semantic memory and backend-owned
  evidence memory as clearly separate XML/JSON sections.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Prompt text identifies semantic memory as model-interpreted context.
  - Prompt text identifies evidence memory as backend-validated context.
  - The memory prompt remains compact within existing memory budgets.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/memory_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

## Sprint 4: Prompt Economy And Duty Separation

**Goal**: Reduce duplicated rules and keep each prompt focused on its duty.

**Demo/Validation**:

- Tool-orchestrator prompt is materially smaller.
- Planner and final-answer prompts retain the necessary safety/product rules.
- Request-shape tests still prove Phase 42 duty separation.

### Task 4.1: Slim Tool-Orchestrator Prompt

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - prompt snapshot/contract tests
- **Description**: Remove planner-like and final-answer-like duplicated rules
  from `@tool_orchestrator_prompt`; keep only tool-call argument policy and
  loop behavior.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Prompt no longer repeats greeting/simple-answer routing rules.
  - Prompt no longer owns final visible answer voice.
  - Prompt still includes read-only boundary, price filter safety, vague ranking
    policy, and tool-call behavior.
  - Tool prompt estimated input tokens decrease from the current baseline.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`

### Task 4.2: Add Planner Memory Duties To Planner Prompt

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - planner contract tests
- **Description**: Add concise planner instructions for producing semantic
  memory hints only when useful and only inside the structured schema.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Planner prompt explains memory patch purpose without duplicating schema
    field/type rules.
  - Planner prompt does not tell the model to persist product facts from
    untrusted text.
  - Prompt remains generalized and not niche-specific.
- **Validation**:
  - Planner prompt tests/snapshots.

### Task 4.3: Keep Final Answer Focused On Visible Output

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - final-answer contract tests
- **Description**: Review final-answer prompt after memory and voice changes so
  it remains focused on user-facing response quality and product-card selection.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Final answer does not duplicate planner route-selection rules.
  - Final answer does not duplicate tool-orchestrator tool-call rules.
  - Product-card selection remains final-answer-owned.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - prompt-builder tests.

## Sprint 5: Global Human Voice Contract

**Goal**: Improve visible assistant tone without increasing internal prompt
cost in tool phases.

**Demo/Validation**:

- Friendly clarifications and final answers are less robotic.
- Tool orchestrator receives no voice contract.
- Tenant expertise still merges cleanly.

### Task 5.1: Add Compact Voice Contract Builder

- **Location**:
  - `lib/chatbot_hub_ve/chat/assistant_voice.ex`
  - `test/chatbot_hub_ve/chat/assistant_voice_test.exs`
- **Description**: Add a compact global voice contract with planner and
  final-answer variants.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Planner variant is shorter and applies only to visible `answer_now` and
    `needs_clarification` text.
  - Final-answer variant includes the full compact voice policy.
  - Tool-orchestrator receives neither variant.
  - Contract is global in Phase 43 and not tenant-configurable.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/assistant_voice_test.exs`

### Task 5.2: Merge Voice Contract With Tenant Expertise

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - prompt-builder tests
- **Description**: Insert the appropriate global voice contract in planner and
  final-answer prompts while preserving tenant expertise ordering and budgets.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Voice contract is present in planner/final-answer prompts.
  - Voice contract is absent from tool-orchestrator prompts.
  - Tenant expertise remains visible to planner/final-answer attempts.
  - Prompt manifests label the voice layer clearly.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

### Task 5.3: Add Human-Like Response Evaluation Cases

- **Location**:
  - local/fake workflow evaluation tests
  - `test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - any existing assistant evaluation fixtures
- **Description**: Add test/evaluation cases for friendly clarification,
  greeting, broad recommendation, and follow-up memory continuity.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Fake provider tests prove voice contract does not break structured output.
  - Evaluations assert no internal terms leak into visible text.
  - Clarification text is concise and user-friendly.
- **Validation**:
  - Focused runtime/evaluation tests.

## Sprint 6: Audit, QA, Deploy, And Archive Readiness

**Goal**: Verify the new memory/prompt workflow locally and on staging with a
real OpenRouter widget session.

**Demo/Validation**:

- `mix precommit` passes.
- Staging deploy succeeds.
- Four-turn OpenRouter widget QA passes.
- Admin audit shows prompt windows, memory patches, and provider attempts.

### Task 6.1: Add Admin Audit Visibility For Memory Patch And Windows

- **Location**:
  - admin attempt detail LiveViews/templates
  - prompt manifest/audit rendering modules
  - LiveView tests if present
- **Description**: Show sanitized memory patch diagnostics and transcript-window
  metadata in existing admin audit surfaces.
- **Dependencies**: Sprints 2-5.
- **Acceptance Criteria**:
  - Operators can see whether a planner memory patch was present, accepted,
    rejected, or absent.
  - Operators can see selected transcript message counts/ranges per attempt.
  - No raw secrets, raw prompts beyond existing sanitized audit, or unredacted
    customer text are exposed.
- **Validation**:
  - Focused admin/prompt manifest tests.

### Task 6.2: Run Local Quality Gates

- **Location**:
  - full repo
- **Description**: Run focused tests first, then the project precommit gate.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Focused test files pass.
  - `mix precommit` passes.
  - Any non-blocking known quality warnings are documented.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`
  - `mix test test/chatbot_hub_ve/chat/memory_patch_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planned_workflow_test.exs`
  - `mix precommit`

### Task 6.3: Commit And Deploy Staging

- **Location**:
  - deployment files and runbooks already used by the project
  - `docs/deployment/staging-runbook.md`
- **Description**: Commit Phase 43 implementation and deploy staging.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Commit contains only Phase 43 related code/docs/tests.
  - Staging deploy succeeds.
  - `/up` health check passes.
  - Migrations are either absent or verified as production-safe.
- **Validation**:
  - Staging deploy command from runbook.
  - `GET /up` health check.

### Task 6.4: Four-Turn OpenRouter Widget QA

- **Location**:
  - staging widget
  - admin chat audit
  - admin attempt detail path
- **Description**: Run one OpenRouter chat session through visible response,
  memory, follow-up, and prompt-window behavior.
- **Dependencies**: Task 6.3.
- **Acceptance Criteria**:
  - Turn 1: `Hola` completes with planner-only visible answer and friendly tone.
  - Turn 2: broad product recommendation routes through tools/final answer or
    asks a focused clarification when genuinely needed.
  - Turn 3: follow-up reference uses planner memory/recent transcript correctly.
  - Turn 4: ambiguous budget/currency or insufficient evidence produces a
    concise human-like clarification.
  - Admin audit shows per-attempt transcript window metadata.
  - Admin audit shows planner memory patch accepted/rejected/absent state.
  - Token totals and attempt counts are recorded in completion notes.
- **Validation**:
  - Manual staging widget QA.
  - Admin attempt detail review.

### Task 6.5: Completion Notes And Archive Handoff

- **Location**:
  - this plan
  - `docs/next-integration-roadmap.md`
  - eventual archive path under `docs/archive/`
- **Description**: After implementation and QA, record completion notes, move
  the plan to archive, and mark Phase 43 complete in the roadmap.
- **Dependencies**: Task 6.4.
- **Acceptance Criteria**:
  - Completion notes include final commit, staging deploy result, health check,
    test commands, QA session, attempt IDs, provider names, token totals, and
    residual risks.
  - Roadmap marks Phase 43 complete only after QA.
  - Active plan is archived.
- **Validation**:
  - Documentation review.

## Sprint 7: Compact Planner Schema And Native Tool Request Boundary

### Task 7.1: Remove Planner-Owned Tool/Evidence Fields

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - planner schema and tests
- **Description**: Reduce `assistant_turn_plan` to the deterministic fields the
  planner actually owns: `turn_action`, `catalog_intent`, `normalized_query`,
  `answer_text`, and `memory_patch`.
- **Acceptance Criteria**:
  - Planner schema has no `tool_plan`, `price_filter`, `ranking_strategy`,
    `required_evidence`, or `recommended_final_effort`.
  - Planner validation does not inject those removed fields back into the
    internal decision map.
  - `turn_action` remains the only routing source of truth.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/planner_decision_test.exs`

### Task 7.2: Keep Tool JSON Only On Native Tool Attempts

- **Location**:
  - OpenRouter request builder
  - native tool-orchestrator phase
  - structured-output contract metadata
- **Description**: Ensure provider `tools` payloads are sent only for
  `tools + tool_choice:auto` attempts and never combined with strict
  `response_format` attempts.
- **Acceptance Criteria**:
  - Planner and final-answer attempts send strict structured output without
    tool arrays.
  - Tool-orchestrator attempts send native tools and `tool_choice:auto` without
    structured response format.
  - Audit metadata reflects that boundary.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`

### Task 7.3: Remove Legacy Orchestration Decision Paths

- **Location**:
  - `lib/chatbot_hub_ve/chat/orchestration_decision.ex`
  - provider probes
  - model-facing schema tests
- **Description**: Delete the legacy tool/schema planner module and remove
  capability probe scenarios that tested `tools + strict response_format` as one
  mixed attempt.
- **Acceptance Criteria**:
  - `ChatbotHubVe.Chat.OrchestrationDecision` no longer exists.
  - OpenRouter capability probes no longer advertise mixed tools/structured
    attempts.
  - Tests no longer expect the removed schema.
- **Validation**:
  - `mix test test/chatbot_hub_ve/operations/open_router_capability_probe_test.exs`
  - `mix test test/chatbot_hub_ve/llm/model_facing_schema_description_test.exs`

### Task 7.4: Final Reasoning From Tenant Settings

- **Location**:
  - final-answer phase
  - widget tenant settings paths
- **Description**: Make final-answer reasoning effort derive from tenant
  min/max settings, not planner recommendations.
- **Acceptance Criteria**:
  - Workflow metadata records `final_effort_source=tenant_settings`.
  - No planner schema enum controls final-answer effort.
  - Local tests cover tenant-setting-driven final effort.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`

### Task 7.5: Focused Tests And Full Quality Gate

- **Location**:
  - all touched code and tests
- **Description**: Run focused tests, the full suite, and local quality gate
  before committing/deploying.
- **Acceptance Criteria**:
  - Focused runtime/provider tests pass.
  - `mix test` passes.
  - `mix precommit` passes or any remaining known baseline is explicitly
    documented.
- **Validation**:
  - `mix test`
  - `mix precommit`

## Testing Strategy

- Start with characterization tests for current prompt inputs and memory.
- Add unit tests for new pure modules:
  - `PromptWindowPolicy`
  - `MemoryPatch`
  - `AssistantVoice`
- Add contract tests for planner schema descriptions and optional memory patch.
- Add prompt-builder tests proving:
  - planner gets bounded recent transcript and planner voice;
  - tool orchestrator gets latest user only and no voice layer;
  - planner-after-tools gets bounded recent transcript plus compact tool state;
  - final answer gets bounded larger transcript and final voice layer.
- Add runtime tests proving missing planner memory patch does not fail or retry.
- Run focused tests after each sprint.
- Run `mix precommit` before staging.
- Run one four-turn real OpenRouter widget QA after deploy.

## Potential Risks And Gotchas

- Planner memory can become stale or overconfident.
  - Mitigation: persist only allowlisted semantic fields, keep values bounded,
    and prioritize latest user message over memory in prompt rules.
- Removing deterministic semantic fallback can temporarily reduce continuity
  until planner patches are reliable.
  - Mitigation: preserve backend-owned evidence memory and compact summaries;
    audit absent memory patches clearly.
- Tool-orchestrator prompt slimming can remove a rule that was accidentally
  doing useful routing work.
  - Mitigation: keep routing in planner tests and add request-shape/runtime
    tests before slimming.
- Fixed message-count windows can omit relevant long-context details.
  - Mitigation: keep compact summaries and memory as the long-context mechanism;
    final answer gets a larger six-message active window.
- Voice rules can make structured attempts verbose.
  - Mitigation: planner gets only a short visible-output voice rule, final
    answer gets the full compact voice contract, tool orchestrator gets none.
- Human-like tone can accidentally soften evidence boundaries.
  - Mitigation: keep evidence and product-card rules stronger than style rules.
- Admin audit can expose too much.
  - Mitigation: reuse sanitized audit renderers and avoid raw provider secrets,
    unredacted customer content, tokens, and private prompts beyond existing
    retention rules.

## Rollback Plan

- Disable planner memory patch application and leave semantic fields blank.
- Revert `PromptWindowPolicy` usage to previous budget-based prompt selection.
- Restore the previous `@tool_orchestrator_prompt` if tool-call quality
  regresses.
- Remove the voice layer from prompt construction if structured output quality
  regresses.
- Keep Phase 42 workflow available as the stable architecture baseline.
- If staging OpenRouter QA fails after deploy, rollback to the last known good
  Phase 42 commit and preserve attempt audit data for diagnosis.
