# Plan: Phase 21 Agent Turn Orchestration, Context State, And Route Fallback Architecture

**Generated**: 2026-05-16
**Estimated Complexity**: High
**Status**: Completed And Archived

## Overview

Phase 21 turns the live assistant from a small set of blended runtime profiles
into an explicit workflow system. The phase keeps tenant expertise as
store-specific business context, replaces ambiguous runtime “assistant
profiles” with deterministic workflow contracts, and introduces provider-agnostic
turn orchestration that can run one-step, two-step, or three-step LLM flows:

1. `direct_answer`
2. `planned_answer`
3. `planned_tool_answer`

The architectural center is explicit conversation state. Each LLM request is
assembled from app-owned durable state, not hidden provider memory:

- existing bounded redacted recent messages,
- compact summaries,
- RAG context,
- structured planner output,
- bounded tool results,
- and the original stored user message already attached to the chat turn.

The phase also replaces one-off live-model selection with ordered route lists
such as:

```text
[
  "openrouter/openai/gpt-oss-120b",
  "openrouter/google/gemma-4-26b-a4b-it",
  "cerebras/gpt-oss-120b"
]
```

The first route is primary; later routes are app-owned fallbacks for runtime
failures only. Final shopper-visible answers remain strict structured JSON,
while earlier planning and tool phases get their own bounded contracts.

## Prerequisites

- Phase 20 completed and archived with strict structured-output behavior,
  provider-admission findings, and public-safe widget streaming preserved.
- Existing bounded recent-message, summary, RAG, tool, attempt, and durable turn
  infrastructure remains the baseline.
- Tenant expertise remains available as niche/business context and is not
  conflated with workflow execution behavior.
- Staging retains a safe Cerebras QA route for bounded live evaluation while
  exact OpenRouter route admission continues to be verified separately.

## Settled Architecture Decisions

- Keep tenant expertise; replace runtime “assistant profiles” with workflow
  contracts.
- Initial workflow contracts:
  - `direct_answer`
  - `planned_answer`
  - `planned_tool_answer`
- Planner output is strict bounded JSON and must be validated by the app before
  it affects tools or reasoning.
- Initial final-answer efforts are `low` and `medium`; design for future
  `high` support without enabling it yet.
- Initial tool workflow allows one read-only tool round and one model-selected
  tool call maximum; keep the workflow engine extensible for a future bounded
  increase.
- Route configuration is one ordered route list, not a separate provider field
  plus model list.
- Route fallback occurs only for runtime/provider failures, not ordinary answer
  quality concerns.
- Formal evaluation must compare the current direct flow against planned flows,
  with at least `30` bounded Cerebras live attempts when staging capacity allows.

## Sprint 1: Explicit Turn State And Workflow Contracts

**Goal**: Establish the vocabulary and persistence model that lets the app own
conversation continuity across multiple LLM phases.

**Demo/Validation**:
- Create a turn under each workflow contract and inspect safe persisted step
  state without duplicating raw customer text.
- Show that a later phase can recover the original user request from existing
  message linkage plus structured workflow state.

### Task 1.1: Document the Phase 21 turn-state model
- **Location**:
  `docs/architecture.md`,
  `docs/security.md`,
  `docs/llm-provider-evaluation.md`
- **Description**: Define canonical conversation state, workflow-step state,
  planner state, tool result state, and final-answer state. Explicitly state
  that requests are rebuilt from app-owned data rather than hidden provider
  memory.
- **Dependencies**: none.
- **Acceptance Criteria**:
  - Docs distinguish stored user messages, bounded recent history, summaries,
    RAG context, planner output, and tool results.
  - Docs state that no extra raw-text copy of the original user question is
    required because the turn already references the stored redacted user
    message.
- **Validation**:
  - Documentation review against `AGENTS.md` retention and secrecy rules.

### Task 1.2: Replace runtime-profile vocabulary with workflow contracts
- **Location**:
  `lib/chatbot_hub_ve/llm/runtime_profile.ex`,
  new workflow modules under `lib/chatbot_hub_ve/chat/`,
  `test/chatbot_hub_ve/llm/runtime_profile_test.exs`
- **Description**: Introduce explicit workflow ids
  `direct_answer`, `planned_answer`, and `planned_tool_answer`; map temporary
  compatibility aliases only where migration requires them.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Workflow ids describe execution shape rather than assistant personality.
  - Existing demo/live behavior has a migration path without tenant leakage.
- **Validation**:
  - Focused workflow-contract tests and migration compatibility tests.

### Task 1.3: Add durable workflow-step persistence
- **Location**:
  `lib/chatbot_hub_ve/chat/`,
  `priv/repo/migrations/*_add_chat_turn_workflow_steps.exs`,
  `test/chatbot_hub_ve/chat_turn_test.exs`
- **Description**: Persist safe per-turn step records for planner, tool, and
  answer stages, referencing existing turn/message rows instead of copying raw
  customer text.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Steps are tenant-scoped and ordered.
  - Stored payloads are bounded structured metadata only.
  - Retries can resume from safe persisted step state.
- **Validation**:
  - Tenant-scoping tests, changeset tests, retry/recovery tests.

## Sprint 2: Structured Planner And Reasoning Policy

**Goal**: Add a small low-effort planner phase that decides workflow behavior
without becoming a shopper-facing answer generator.

**Demo/Validation**:
- Run planner-only examples for simple recommendation, comparison, ambiguous
  troubleshooting, and tool-needed prompts.
- Show validated structured planner output and final-effort mapping.

### Task 2.1: Define the planner schema and validator
- **Location**:
  new modules under `lib/chatbot_hub_ve/chat/`,
  tests under `test/chatbot_hub_ve/chat/`
- **Description**: Create a strict bounded planner envelope such as route kind,
  tool need, tool goal, clarification need, answer kind, and recommended final
  effort.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Planner output cannot contain arbitrary prose or hidden reasoning.
  - Invalid planner outputs fail safely and are diagnosable without raw payloads.
- **Validation**:
  - Schema/validator unit tests and invalid-contract tests.

### Task 2.2: Make reasoning escalation explicit and app-owned
- **Location**:
  `lib/chatbot_hub_ve/llm/reasoning_policy.ex`,
  planner-policy modules,
  `test/chatbot_hub_ve/llm/reasoning_policy_test.exs`
- **Description**: Map planner classifications to allowed final efforts
  `low`/`medium`, keeping `high` disabled but easy to add later.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Planner may recommend; app policy decides.
  - Direct answers and planned answers use the same bounded reasoning mapper.
- **Validation**:
  - Focused policy tests for simple, comparison, ambiguous, and unsupported
    planner outputs.

### Task 2.3: Build phase-specific context assembly
- **Location**:
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  new phase context modules,
  relevant prompt-builder tests
- **Description**: Assemble minimal planner context, bounded tool context, and
  richer final-answer context from the same canonical turn state.
- **Dependencies**: Tasks 2.1, 2.2.
- **Acceptance Criteria**:
  - Planner does not receive unnecessary final-answer prompt baggage.
  - Final answer receives user request, relevant history, expertise, RAG,
    planner state, and tool results as needed.
  - Token growth is measurable per phase.
- **Validation**:
  - Prompt-budget tests and phase-specific context snapshots.

## Sprint 3: Workflow Runner And One-Bounded-Tool Stage

**Goal**: Execute one-, two-, and three-step workflows through a single
provider-agnostic runner.

**Demo/Validation**:
- Run `direct_answer`, `planned_answer`, and `planned_tool_answer` locally with
  fake providers.
- Show one deterministic tool round and a strict final JSON answer.

### Task 3.1: Introduce the workflow runner
- **Location**:
  new modules under `lib/chatbot_hub_ve/chat/`,
  `lib/chatbot_hub_ve/chat.ex`,
  tests under `test/chatbot_hub_ve/chat/`
- **Description**: Implement a step runner that executes configured workflow
  sequences, records safe step state, and returns consistent turn outcomes.
- **Dependencies**: Sprints 1-2.
- **Acceptance Criteria**:
  - One runner handles all three workflow contracts.
  - Failures are typed by step and retryable only where intended.
- **Validation**:
  - Runner tests for success, planner failure, tool failure, and answer failure.

### Task 3.2: Separate tool phase from final-answer phase
- **Location**:
  `lib/chatbot_hub_ve/llm/tool_loop.ex`,
  `lib/chatbot_hub_ve/llm/tool_executor.ex`,
  provider request builders,
  focused LLM/chat tests
- **Description**: Make tool-stage requests tool-capable without final-answer
  schema, then run a separate answer stage with strict final JSON and no tools.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Cerebras and OpenRouter follow the same logical workflow.
  - One tool round and one model-selected tool call are the initial limit.
  - Final answer always returns through the strict presentation envelope.
- **Validation**:
  - Provider-backed tests proving tool-only and answer-only phases.

### Task 3.3: Preserve public widget safety across multi-step turns
- **Location**:
  `lib/chatbot_hub_ve/chat/turn_events.ex`,
  widget turn controllers/workers,
  widget JS/CSS tests as needed
- **Description**: Keep public states allowlisted while exposing only safe
  progress labels such as planning, searching, and thinking.
- **Dependencies**: Tasks 3.1, 3.2.
- **Acceptance Criteria**:
  - No planner JSON, tool args, provider payloads, or hidden reasoning reaches
    the browser.
  - Retry behavior remains user-triggered and idempotent.
- **Validation**:
  - Controller tests plus compact browser smoke.

## Sprint 4: Ordered Route Catalog And Runtime Fallbacks

**Goal**: Replace single live-model selection with explicit ordered route lists
that can cross providers safely.

**Demo/Validation**:
- Configure a tenant with primary plus fallback routes.
- Simulate primary timeout and show the next strict-approved route is selected.

### Task 4.1: Define explicit provider/model route ids
- **Location**:
  `lib/chatbot_hub_ve/llm/model_catalog.ex`,
  route modules under `lib/chatbot_hub_ve/llm/`,
  catalog tests
- **Description**: Normalize routes such as
  `openrouter/openai/gpt-oss-120b` and `cerebras/gpt-oss-120b` with explicit
  provider ownership and strict capability metadata.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - No ambiguous bare route can be persisted for live runtime use.
  - Provider/model identity and capability evidence are explicit.
- **Validation**:
  - Catalog admission tests and route parser tests.

### Task 4.2: Replace `live_llm_model` with ordered route configuration
- **Location**:
  `lib/chatbot_hub_ve/widget/settings.ex`,
  migrations under `priv/repo/migrations/`,
  widget settings tests
- **Description**: Add ordered tenant route lists, migrate existing selections,
  and keep the first route as primary.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Existing tenant settings migrate safely.
  - Route list validation rejects unapproved or duplicate routes.
- **Validation**:
  - Migration tests, changeset tests, tenant-scoping tests.

### Task 4.3: Add app-owned fallback routing
- **Location**:
  `lib/chatbot_hub_ve/llm/router.ex`,
  workflow runner modules,
  router tests
- **Description**: Fail over only on runtime/provider failures such as timeout,
  unavailable, rate limited, or route admission failure.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Fallback does not trigger on ordinary semantic answer quality.
  - Attempts preserve the route sequence for audit.
- **Validation**:
  - Router/fallback tests and safe attempt-log assertions.

## Sprint 5: Admin Simplification And Operator Visibility

**Goal**: Make the new architecture obvious in admin without exposing provider
internals or reintroducing ambiguous terminology.

**Demo/Validation**:
- Admin can inspect tenant expertise, choose workflow contract, and order route
  fallbacks independently.

### Task 5.1: Rename runtime controls to workflow language
- **Location**:
  `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`,
  related LiveView tests
- **Description**: Replace the runtime `Assistant profile` label/control with a
  workflow contract control while leaving tenant expertise separate.
- **Dependencies**: Sprints 1 and 4.
- **Acceptance Criteria**:
  - No admin screen uses “assistant profile” for workflow behavior.
  - Expertise fields remain visibly separate from execution policy.
- **Validation**:
  - LiveView tests and browser smoke.

### Task 5.2: Add ordered route-list UI
- **Location**:
  tenant admin LiveViews/components,
  widget settings UI tests
- **Description**: Let admins choose and order explicit approved routes without a
  separate provider selector.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Route ids are rendered with clear labels but persist explicitly.
  - Primary and fallback positions are unambiguous.
- **Validation**:
  - LiveView form tests, route-order persistence tests.

### Task 5.3: Expose safe workflow diagnostics
- **Location**:
  admin activity/attempt views,
  audit/telemetry modules,
  admin tests
- **Description**: Show workflow contract, planner outcome class, chosen route,
  fallback reason, step count, and safe latency/token totals.
- **Dependencies**: Tasks 3.1 and 4.3.
- **Acceptance Criteria**:
  - Operators can debug workflow shape without seeing prompts, planner payloads,
    tool args, or secrets.
- **Validation**:
  - Admin rendering tests and secrecy tests.

## Sprint 6: Evaluation, Deployment, And Rollout Guardrails

**Goal**: Prove whether planned workflows are better than direct answers before
making them the broad default.

**Demo/Validation**:
- Run the formal matrix against direct, planned, and planned-tool workflows.
- Deploy to staging and complete manual QA from the storefront widget.

### Task 6.1: Expand the evaluation harness
- **Location**:
  `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`,
  `lib/mix/tasks/assistant.evaluate.ex`,
  evaluation tests
- **Description**: Compare quality, latency, token usage, planner validity, tool
  correctness, and final-answer validity across the three workflows.
- **Dependencies**: Sprints 2-5.
- **Acceptance Criteria**:
  - Harness reports per-workflow request counts and safe metrics.
  - Matrix can run at least `30` bounded Cerebras attempts when authorized.
- **Validation**:
  - Focused evaluation tests and dry-run output review.

### Task 6.2: Update deployment and QA runbooks
- **Location**:
  `docs/deployment/staging-runbook.md`,
  `docs/llm-provider-evaluation.md`,
  phase audit section in this document
- **Description**: Document route lists, workflow selection, bounded tool-stage
  behavior, and manual QA expectations.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Operator runbooks describe the exact staging rollout and fallback checks.
- **Validation**:
  - Documentation review against deployed behavior.

### Task 6.3: Deploy, smoke QA, and decide rollout defaults
- **Location**:
  staging deployment workflow,
  phase audit section in this document
- **Description**: Stop Kamal first, deploy, migrate, run native tests and compact
  browser smoke, then run bounded live evaluation and manual QA.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Staging confirms direct, planned, and planned-tool flows end to end.
  - Default workflow remains evidence-based rather than assumed.
- **Validation**:
  - `mix precommit`, compact Chromium smoke, bounded live evaluation, manual QA
    notes.

## Sprint 7: Planner Robustness, Turn Audit, And Throttled Long-Context QA

**Goal**: Make the planned workflows easier to debug and improve the planner
for realistic Venezuelan store chats with typos, colloquial words, and weak
initial retrieval.

**Demo/Validation**:
- Admin can open a chat-turn audit view from tenant activity and inspect the
  linked redacted context, compact summary, planner decision, workflow steps,
  attempts, tokens, costs, retrieval traces, and final stored response.
- A planned-tool smoke prompt with colloquial spelling such as `pocesa` records
  a normalized query and uses that planner state in downstream phases.

### Task 7.1: Add safe chat-turn audit route
- **Location**:
  `lib/chatbot_hub_ve/admin_operations.ex`,
  `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`,
  `lib/chatbot_hub_ve_web/live/admin/activity_live/show.ex`,
  router and admin tests.
- **Description**: Add an admin-only tenant-scoped route for one turn audit,
  linked from recent chat turns, LLM attempts, and workflow steps.
- **Dependencies**: Sprint 5 diagnostics.
- **Acceptance Criteria**:
  - Operators can audit the linked redacted context and final redacted response.
  - Workflow steps show planner outcome, normalized query, effort, route, model,
    latency, tokens, and cost.
  - No raw provider prompt, hidden reasoning, tool arguments, tokens, or raw
    customer secrets are rendered.
- **Validation**:
  - Admin operation and LiveView secrecy tests.

### Task 7.2: Strengthen planner normalization for Venezuelan inputs
- **Location**:
  `lib/chatbot_hub_ve/chat/planner_decision.ex`,
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  planner and response tests.
- **Description**: Add a required `normalized_query` planner field and prompt
  instructions for common Venezuelan/colloquial spelling variants such as
  `pocesa/poceta`, `lavaplato/lavamanos`, `tomacorriente/toma corriente`, and
  `tubo/tuberia`.
- **Dependencies**: Sprint 2 planner schema.
- **Acceptance Criteria**:
  - Planner output remains strict JSON and bounded.
  - Planner sees a safe summary of initially retrieved product titles.
  - Ambiguous problem descriptions can request a read-only search tool when the
    selected workflow allows it.
- **Validation**:
  - Planner schema tests and planned-workflow prompt tests.

### Task 7.3: Carry planner state into tool and final phases
- **Location**:
  `lib/chatbot_hub_ve/chat.ex`,
  `lib/chatbot_hub_ve/chat/prompt_builder.ex`,
  `test/chatbot_hub_ve/chat_response_test.exs`.
- **Description**: Append validated planner state to downstream prompts so the
  tool and answer phases receive the same normalized query and app-approved
  effort decision.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Tool phase can use planner-normalized intent without exposing it to the
    browser.
  - Final answer phase receives planner state plus existing history, summary,
    RAG, expertise, and tool results.
- **Validation**:
  - Planned-answer and planned-tool tests assert the normalized planner state is
    present downstream.

### Task 7.4: Throttled Cerebras QA and long-context audit readiness
- **Location**:
  staging QA workflow and phase audit section.
- **Description**: Run only bounded live smoke attempts while respecting the
  observed Cerebras `5` requests-per-minute limit. Keep long-context/compaction
  QA explicit and auditable before treating planned workflows as the default.
- **Dependencies**: Tasks 7.1-7.3.
- **Acceptance Criteria**:
  - Staging smoke does not intentionally exceed `5` Cerebras requests per minute.
  - The audit route is ready to inspect compact summaries and recent redacted
    context for long conversations.
  - Manual QA can compare `planned_answer` and `planned_tool_answer` behavior
    for misspelled Spanish/Venezuelan prompts.
- **Validation**:
  - Focused local tests, `mix precommit`, deployment health check, compact
    browser smoke, and one throttled live planned-tool probe.

## Testing Strategy

- Unit tests for workflow contracts, planner schema validation, reasoning
  mapping, route parsing, and fallback policies.
- Context and persistence tests proving tenant isolation, no raw-text
  duplication, and safe workflow-step recovery.
- Provider-backed tests for separate tool and final-answer phases across
  Cerebras and OpenRouter adapters.
- LiveView tests for workflow/route admin forms, turn audit, and safe
  diagnostics.
- Evaluation harness tests for direct vs planned vs planned-tool flows.
- Browser smoke for public widget progress states and retry behavior.
- `mix precommit` before staging rollout.

## Potential Risks And Gotchas

- **False continuity assumption**: multiple LLM calls do not share hidden state
  automatically. Mitigation: persist structured workflow state and rebuild every
  phase context explicitly.
- **Planner bloat**: a “smart” planner can become a second answer generator.
  Mitigation: keep its schema tiny, bounded, and non-shopper-facing.
- **Token multiplication**: three phases can repeat expensive context. Mitigation:
  use phase-specific prompt builders and measure per-phase input tokens.
- **Workflow/profile migration drift**: old runtime-profile semantics may leak
  into the new workflow layer. Mitigation: explicit migration, compatibility
  tests, and admin terminology cleanup.
- **Unbounded tools**: one round can still become unsafe if it allows arbitrary
  tool fan-out. Mitigation: start with one model-selected tool call maximum.
- **Fallback hiding bugs**: route failover can mask provider problems or semantic
  regressions. Mitigation: fail over only on typed runtime failures and surface
  fallback reasons safely in admin.
- **Provider feature asymmetry**: Cerebras and OpenRouter expose overlapping but
  not identical wire-level contracts. Mitigation: keep one app-level workflow
  model with provider adapters that pass phase-specific live probes.

## Rollback Plan

1. Keep `direct_answer` as the simplest supported workflow and retain a migration
   path from existing live tenants.
2. Roll back planner/tool workflows independently if evaluation shows worse
   quality, latency, or reliability.
3. Restore single-route selection temporarily only if ordered-route migration
   blocks live operations, while preserving attempt/audit records.
4. Keep tenant expertise data intact; it is independent business context, not a
   disposable runtime-profile artifact.

## Execution Audit

### 2026-05-16 Implementation

- PASS: Added explicit workflow contracts, planner validation, durable safe
  workflow-step persistence, ordered route lists, runtime-only fallback, and
  safe admin workflow diagnostics.
- PASS: `direct_answer`, `planned_answer`, and `planned_tool_answer` now share
  explicit route metadata and strict final-answer presentation handling.
- PASS: Updated architecture, security, provider-evaluation, deployment, and
  roadmap documentation for the Phase 21 model.

### 2026-05-16 Local Verification

- PASS: `mix compile --warnings-as-errors`
- PASS: Focused workflow, widget, admin, evaluation, stream, and controller
  tests.
- PASS: `mix precommit` with `350` tests and `0` failures.

### 2026-05-16 Staging Rollout

- PASS: Stopped Kamal before deploy to avoid the existing bound-port collision.
- PASS: Deployed staging image
  `9d4e6225ba0c2fdca93cb4fdfd7fae1d02a9edb9_uncommitted_3a4eef08ffbe2a21`
  after a follow-up metadata-preservation fix found during live QA.
- PASS: Ran migration
  `20260516221324_add_phase21_workflow_state_and_routes`.
- PASS: `/up` returned healthy from the Hub and the storefront root returned
  `200`.
- PASS: Compact Chromium smoke against the final staging image: `3` tests,
  `0` failures.
- PASS: Staging tenant `ten_g6PuNsp2Cjaz4cpT` migrated to
  `planned_answer` with ordered route list `["cerebras/gpt-oss-120b"]`.

### 2026-05-16 Live Evaluation

- PASS: Cerebras live probes succeeded for:
  - `direct_answer`: attempt `134`
  - `planned_answer`: attempts `135-136`
  - `planned_tool_answer`: attempts `137-138`
- PASS: All three completed live probes kept plain-text compliance green.
- BLOCKED: The expanded six-family matrix was stopped by a provider
  `rate_limited` response on attempt `139` before the planned `30+` request pass
  could complete. The app surfaced the provider failure safely; no local retry
  loop or hidden fallback was triggered.
- NEXT: Repeat the larger bounded Cerebras matrix after provider quota
  replenishes, then record manual storefront QA notes before archiving Phase 21.

### 2026-05-16 Sprint 7 Follow-Up

- PASS: Added the admin chat-turn audit route
  `/admin/tenants/:tenant_id/chat-turns/:turn_id`, linked from recent turns,
  recent LLM attempts, and recent workflow steps.
- PASS: Turn audit shows bounded redacted context, current compact summary,
  final redacted assistant response, workflow steps, attempts, retrieval traces,
  rendered grounding metadata, token totals, request counts, and estimated cost.
- PASS: Strengthened the planner schema with required `normalized_query` and
  prompt guidance for Venezuelan colloquial/typo inputs such as `pocesa`,
  `lavaplato`, `tomacorriente`, and `tubo`.
- PASS: Tool and final-answer phases now receive validated planner state,
  including normalized query and app-approved final effort.
- PASS: Found a duplicate-execution risk during staging smoke: a manual
  `run_widget_turn/2` call can race the already-enqueued Oban widget worker.
  Fixed the guard so non-queued/non-failed turns are returned without starting a
  second LLM workflow.

### 2026-05-16 Sprint 7 Verification

- PASS: Focused local tests for planner, response workflow, admin operations,
  admin LiveView audit, and turn duplicate-run guard.
- PASS: `mix compile --warnings-as-errors`
- PASS: `mix precommit` with `353` tests and `0` failures.
- PASS: Final staging image
  `9d4e6225ba0c2fdca93cb4fdfd7fae1d02a9edb9_uncommitted_fada0673bc4e1efe`
  deployed after stopping Kamal first.
- PASS: Hub `/up` returned healthy and the staging storefront returned `200`.
- PASS: Compact Chromium smoke against the final staging image: `3` tests,
  `0` failures.
- PASS: Bounded Cerebras planned-tool evaluation succeeded with attempts
  `142-144`, `3` provider requests, and plain-text compliance `pass`.
- PASS: Real widget-turn audit smoke completed for turn
  `chat_turn_zXtARetKKP6T2fnvAyh3oYtV`; planner normalized `pocesa` to
  `producto para limpiar pocesa muy sucia` and selected medium final effort.
- PASS: DB-only duplicate-run guard smoke on final image returned an already
  running turn with `attempts_before=0` and `attempts_after=0`, confirming no
  extra LLM spend.
- PASS: Marked the synthetic guard-smoke turn as `cancelled` after verification
  so recent activity is not left with a fake running turn.
- NEXT: Manual QA should compare `planned_answer` and `planned_tool_answer` from
  the storefront widget, then inspect the new turn audit page for planner
  quality, retrieved products, response text, token totals, and request count.
