# Phase 38: OpenRouter Native Tool-Orchestrated Chat Runtime

**Generated**: 2026-05-25
**Estimated Complexity**: High
**Status**: Completed and archived after staging deployment and OpenRouter
widget-path QA

## Overview

Phase 38 replaces the remaining pseudo-tool orchestration in planner/final
schemas with OpenRouter-native tool calling for the production provider path.
OpenRouter becomes the reference runtime for agentic tool reasoning, while
Cerebras remains a simpler strict structured-output parity path unless later
evidence shows native tool orchestration is worth adding there too.

The target workflow is:

1. A compact OpenRouter tool-orchestrator attempt receives the current user
   turn, bounded memory/recent context, tenant expertise, and native read-only
   tools.
2. The model either answers a safe simple non-catalog turn, asks a clarification
   when required, or emits native `tool_calls`.
3. The backend executes tool calls server-side, records tool/provider path
   events, and loops with tool results up to a tenant-configurable maximum.
4. When no more tool calls are needed, the backend sends a separate final
   answer attempt with compact evidence/tool-chain context and strict
   `response_format` for render-safe output.
5. The final answer is grounded only in backend tool evidence and uses
   `tool_choice: "none"` for audit symmetry if OpenRouter admits that request
   shape without a `tools` array. If OpenRouter rejects or degrades that shape,
   the runtime records the probe result and omits `tool_choice` on final answer.

This phase keeps the read-only e-commerce contract. It must not add cart,
checkout, order mutation, product mutation, support handoff, browser-exposed
provider credentials, or unbounded transcript persistence.

## Confirmed Product Decisions

- OpenRouter is the first implementation target. Cerebras should be kept simple
  and only adjusted enough to keep existing strict planner/final-answer tests
  passing.
- Replace the catalog retrieval tool exposed to OpenRouter with
  `search_catalog`.
- `search_catalog` should include price-filter and ranking parameters so the
  model uses native tool arguments rather than pseudo-tool JSON fields in
  planner/final schemas.
- Ambiguous price filters such as "menos de 15" should be clarified by the
  model before a tool call when the currency cannot be inferred safely.
- Native tool loop maximum should default to `3` rounds and be tenant
  configurable.
- Final answer should use `tool_choice: "none"` for audit symmetry, but should
  not send a `tools` array unless OpenRouter requires it and live probes prove
  it improves behavior.
- Remove planner/final pseudo-tool fields such as `tool_plan`, `status:
  "needs_tool"`, and `tool_request` from the OpenRouter production path.
- Staging proof must include a real OpenRouter widget session with a simple
  `Hola` turn and a product query that forces a native `search_catalog` tool
  call before final strict answer.

## OpenRouter Contract Targets

The OpenRouter request contract should align with documented request
parameters:

- Tool-orchestrator attempts:
  - `tools`: OpenAI-shaped function tools.
  - `tool_choice`: `"auto"`.
  - `parallel_tool_calls`: `false` only after route admission confirms the
    selected model/provider path accepts it reliably.
  - `structured_outputs`: only when paired with a strict `response_format`;
    otherwise omit it for native tool-call attempts that do not require a
    structured assistant message.
  - `reasoning`: enabled according to tenant/per-phase reasoning policy.
  - `stream`: `false`.
- Final-answer attempts:
  - `response_format.type`: `"json_schema"`.
  - `response_format.json_schema.strict`: `true`.
  - `structured_outputs`: `true`.
  - `tool_choice`: `"none"` without `tools` when admitted; otherwise omit.
  - `stream`: `false`.

## Sprint 1: OpenRouter Request Contract Alignment

**Goal**: Make the request builder able to emit the exact OpenRouter parameter
shapes needed by Phase 38, with safe admission tests before runtime changes.

**Demo/Validation**:

- Unit tests show the exact JSON sent for tool-orchestrator, tool-loop, and
  final-answer attempts.
- OpenRouter probes report whether `tool_choice: "none"` without `tools` and
  `parallel_tool_calls: false` are accepted for the configured primary model.

### Task 1.1: Add OpenRouter Structured Outputs Parameter Support

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Add explicit `structured_outputs` serialization for
  OpenRouter requests when enabled by opts/request metadata. Keep it separate
  from model capability metadata so audits can distinguish capability from
  request shape.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Final-answer strict schema requests can send `structured_outputs: true`.
  - Tool-only orchestrator requests omit `structured_outputs` unless a strict
    response format is also present.
  - Attempt metadata records `structured_outputs_sent`.
- **Validation**:
  - Focused OpenRouter request builder tests.

### Task 1.2: Add Tool Choice And Parallel Tool Call Admission Modes

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_capability_probe.ex`
  - `lib/mix/tasks/openrouter.capability_probe.ex`
  - `test/chatbot_hub_ve/operations/open_router_capability_probe_test.exs`
- **Description**: Extend probes to check:
  - `tools + tool_choice:auto`
  - `tools + tool_choice:auto + parallel_tool_calls:false`
  - strict final response format with `structured_outputs:true`
  - strict final response format with `structured_outputs:true` and
    `tool_choice:none` without `tools`
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Probe result marks each parameter combination as admitted, rejected, or
    degraded with sanitized provider diagnostics.
  - Runtime can use probe/admission metadata rather than assuming
    `parallel_tool_calls:false` or final `tool_choice:none` is always safe.
- **Validation**:
  - Probe unit tests with mocked OpenRouter responses.
  - Optional live probe on staging before enabling Phase 38 runtime.

### Task 1.3: Preserve Non-Streaming Runtime Calls

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `lib/chatbot_hub_ve/chat/runtime/*`
- **Description**: Keep planner/tool/final orchestration calls on
  `stream:false`; document that widget SSE can still stream backend progress
  events while provider calls complete as whole backend attempts.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Phase 38 runtime paths do not require provider token streaming.
  - Widget progress still reports tool progress/status from backend events.
- **Validation**:
  - Existing widget stream tests plus focused runtime tests.

## Sprint 2: Native `search_catalog` Tool Contract

**Goal**: Move search, price comparison, availability, and ranking decisions
into native OpenRouter tool arguments instead of planner/final pseudo-tool
schemas.

**Demo/Validation**:

- OpenRouter tool list exposes `search_catalog`, `get_product_context`, and
  optionally `get_live_facts`.
- `search_catalog` can represent price filters, ranking strategy, availability
  constraints, and evidence requirements.

### Task 2.1: Define `search_catalog` Tool Schema

- **Location**:
  - `lib/chatbot_hub_ve/llm/tools.ex`
  - `test/chatbot_hub_ve/llm/tools_test.exs`
- **Description**: Replace or alias `search_products` for the OpenRouter
  production tool list with `search_catalog`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Tool schema includes:
    - `query`
    - `limit`
    - `price_filter.operator`: `none`, `lt`, `lte`, `gt`, `gte`, `eq`,
      `between`
    - `price_filter.amount`
    - `price_filter.amount_max`
    - `price_filter.currency`: `USD` or `VES`
    - `ranking_strategy`: `relevance`, `cheapest`, `most_expensive`,
      `best_value`, `neutral_comparison`
    - `availability_required`
    - `required_evidence`
  - The tool description tells the model to ask a clarification before calling
    the tool when a price amount is ambiguous and currency cannot be inferred.
  - Tool schema remains read-only.
- **Validation**:
  - Tool serialization tests.

### Task 2.2: Execute `search_catalog` Server-Side

- **Location**:
  - `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`
  - `lib/chatbot_hub_ve/rag/*`
  - `test/chatbot_hub_ve/llm/tool_plan_executor_test.exs`
  - `test/chatbot_hub_ve/rag/*`
- **Description**: Map `search_catalog` arguments to existing RAG retrieval,
  price filtering, live facts enrichment, and ranking behavior.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Price filters apply only when currency is explicit or safely inferred.
  - Ambiguous currency tool calls return a sanitized tool result indicating
    clarification is required, not an invented comparison.
  - Ranking strategy is reflected in evidence metadata and ordering.
  - No tenant can retrieve another tenant's products.
- **Validation**:
  - Focused RAG/tool executor tests for price filters, ambiguous currency,
    ranking, availability, and tenant isolation.

### Task 2.3: Deprecate Pseudo-Tool Tool Names In OpenRouter Path

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/chat/runtime/*`
  - related tests
- **Description**: Stop using planner/final JSON fields as the tool decision
  mechanism for OpenRouter. Keep a temporary compatibility seam only where
  needed for Cerebras or old tests.
- **Dependencies**: Tasks 2.1 and 2.2.
- **Acceptance Criteria**:
  - OpenRouter native tool path no longer depends on planner `tool_plan`.
  - Final answer schema no longer needs `status: "needs_tool"` or
    `tool_request` in the OpenRouter path.
  - Legacy compatibility is isolated and documented.
- **Validation**:
  - Runtime tests proving OpenRouter native tool calls drive tool execution.

## Sprint 3: OpenRouter Native Tool-Orchestrator Runtime

**Goal**: Introduce a compact native tool-orchestrator phase that can reason
about whether tools are needed without carrying the full final-answer prompt.

**Demo/Validation**:

- Simple greeting can finish without tool calls.
- Catalog query can produce a native `search_catalog` tool call.
- Ambiguous price query asks a clarification before tool execution.

### Task 3.1: Build Compact Tool-Orchestrator Prompt

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/runtime/*`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Add a prompt kind for native tool orchestration with only
  the context needed to decide on tool use: current user turn, compact memory,
  relevant transcript, tenant expertise, and tool policy.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Tool-orchestrator prompt excludes final-answer rendering instructions.
  - It does not include full historical transcript or full rendered evidence
    unless required by the active turn.
  - Prompt manifests identify `prompt_kind=tool_orchestrator`.
- **Validation**:
  - Prompt builder tests and context manifest tests.

### Task 3.2: Implement Native Tool-Orchestrator Phase

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/runtime/*`
  - `test/chatbot_hub_ve/chat/runtime/*`
- **Description**: Add an OpenRouter-first phase that sends native tools with
  `tool_choice:auto`, receives native `tool_calls`, and records no-tool-call
  content for possible simple/clarification responses.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Native `tool_calls` become backend tool execution requests.
  - No-tool-call simple answers can finish planner-only when safe.
  - No-tool-call clarification answers can finish without final answer when the
    requested clarification is visible and safe.
  - Catalog answers still require tool evidence before final answer.
- **Validation**:
  - Runtime tests for simple greeting, catalog tool call, and clarification.

### Task 3.3: Keep Cerebras Compatibility Simple

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/*`
  - Cerebras-related tests
- **Description**: Keep Cerebras on the existing strict structured planner and
  final answer path or a simple compatibility route, avoiding a parallel native
  tool architecture in this phase.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Existing Cerebras tests pass.
  - Runtime branch is explicit and auditable.
  - No complex Cerebras-specific tool loop is added.
- **Validation**:
  - Existing Cerebras request builder/runtime tests.

## Sprint 4: Bounded Reasoning Tool Loop

**Goal**: Execute native tool calls in a bounded, auditable loop that returns
only compact tool-result context to the model.

**Demo/Validation**:

- A product turn can call `search_catalog`, receive tool results, and stop when
  the model emits no further tool calls.
- Max tool rounds default to `3` and are tenant configurable.

### Task 4.1: Add Tenant Runtime Setting For Native Tool Rounds

- **Location**:
  - tenant settings schema/context paths
  - admin tenant settings LiveView
  - tests
- **Description**: Add `max_native_tool_rounds` with default `3`, minimum `0`,
  and maximum `3`.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Tenant operators can configure the value.
  - Runtime reads the tenant value for OpenRouter native tool loop.
  - Existing tenants default to `3`.
- **Validation**:
  - Context, migration, and LiveView tests.

### Task 4.2: Implement Loop Stop And Exhaustion Rules

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/*`
  - `test/chatbot_hub_ve/chat/runtime/*`
- **Description**: Loop while OpenRouter returns native `tool_calls`; stop when
  no tool calls are returned. Fail safely when max rounds are exhausted.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Each round is a separate LLM attempt with provider usage captured.
  - Tool execution failures are returned as tool-result evidence, not hidden.
  - Max-round exhaustion produces a clear admin-visible failure and a safe
    customer response.
- **Validation**:
  - Runtime tests covering zero, one, multiple, and exhausted tool rounds.

### Task 4.3: Compact Tool Result Context

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `lib/chatbot_hub_ve/chat/prompt_manifest.ex`
  - related tests
- **Description**: Pass compact XML-wrapped JSON tool results back to
  OpenRouter. Include product identities, price facts, currency basis,
  availability, evidence status, and limitations without repeating full final
  prompts.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Tool-result messages are parseable and bounded.
  - Evidence contains enough information for the model to decide whether more
    tools are needed.
  - Prompt manifests remain sanitized and seven-day retention-compatible.
- **Validation**:
  - Evidence contract and prompt manifest tests.

## Sprint 5: Final Strict Evidence Answer

**Goal**: Make final answer a separate strict structured-output attempt that
cannot request more tools and can only answer from accumulated evidence.

**Demo/Validation**:

- Final answer receives the tool chain summary and evidence.
- Final answer returns strict `assistant_answer` JSON.
- Backend validates selected products against evidence before rendering.

### Task 5.1: Simplify Final Answer Schema

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - related tests
- **Description**: Remove OpenRouter pseudo-tool fields from the final answer
  schema: `status`, `tool_request`, and any tool-planning field that belongs in
  native tool calls.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Final schema only describes final visible answer and product card
    selections.
  - Final schema remains strict and render-safe.
  - Backend still rejects unsupported product selections.
- **Validation**:
  - Structured final answer contract tests.

### Task 5.2: Send Final Answer With Strict Schema And Tool Choice None

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - tests
- **Description**: Send `response_format`, `structured_outputs:true`, and
  admitted `tool_choice:none` without `tools` for the final answer. Fall back to
  omitting `tool_choice` if live admission says OpenRouter rejects or degrades
  that parameter shape.
- **Dependencies**: Task 5.1 and Sprint 1 probes.
- **Acceptance Criteria**:
  - Attempt metadata shows final answer did not send tools.
  - Attempt metadata records whether `tool_choice:none` was sent or omitted.
  - Final answer cannot trigger another tool loop.
- **Validation**:
  - OpenRouter request builder tests.
  - Runtime final answer tests.

### Task 5.3: Strengthen Evidence-Only Rendering

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - related tests
- **Description**: Ensure visible answer text and selected product cards are
  derived from allowed evidence. Preserve the Phase 37 backend guardrails
  against invented product cards and unsupported product claims.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Unsupported selected products are discarded.
  - If evidence is insufficient, final answer explains the limitation and asks
    for the minimum useful clarification.
  - Price comparisons mention only evidence-backed comparable prices/currency.
- **Validation**:
  - Final answer normalization and grounding tests.

## Sprint 6: Admin Observability And Provider Path Audit

**Goal**: Make native tool orchestration understandable in the admin audit UI
without exposing raw prompts, credentials, raw customer text, or raw provider
bodies.

**Demo/Validation**:

- Admin can see request-shape flags, native tool rounds, tool names, tool
  statuses, model/provider selected, and final evidence status.

### Task 6.1: Capture Native Tool Path Metadata

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/llm/provider_path_events.ex`
  - runtime attempt metadata helpers
  - tests
- **Description**: Record sanitized metadata for:
  - `tools_sent`
  - `tool_choice_sent`
  - `tool_choice_value`
  - `parallel_tool_calls_sent`
  - `structured_outputs_sent`
  - `native_tool_round`
  - `native_tool_names`
  - `native_tool_status`
  - `final_tool_choice_none_sent`
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - Metadata is present on attempts and provider path events.
  - No raw tool arguments containing customer text are exposed unredacted.
  - Provider failures identify whether the provider, model, parameter shape, or
    backend tool execution was the likely source.
- **Validation**:
  - Attempt metadata and provider path event tests.

### Task 6.2: Update Admin Attempt UI

- **Location**:
  - admin LiveView paths for chat/attempt inspection
  - LiveView tests
- **Description**: Display native tool-loop diagnostics compactly: tool rounds,
  request shape flags, provider path, and evidence status.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Operators can distinguish planner/simple, native tool loop, and final
    answer attempts.
  - Tool results are summarized, not raw dumped.
  - UI remains horizontally scannable.
- **Validation**:
  - LiveView tests and focused browser QA if UI changes are material.

### Task 6.3: Add Native Tool Loop QA Report Command

- **Location**:
  - `lib/mix/tasks/assistant.*.ex`
  - tests where practical
- **Description**: Add or update a local/staging audit command that reports the
  most recent OpenRouter native tool session and request-shape flags for manual
  QA.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Command output identifies whether the expected `search_catalog` call,
    tool result, and final strict answer happened.
  - Output is sanitized and compact.
- **Validation**:
  - Task smoke with local fixture data where available.

## Sprint 7: Staging Rollout And Real Widget QA

**Goal**: Prove the new OpenRouter native tool runtime through the real widget
path and keep rollback straightforward.

**Demo/Validation**:

- A real OpenRouter widget session completes:
  - Turn 1: `Hola`, no tool needed.
  - Turn 2: a product query that forces native `search_catalog` tool call and
    final strict answer from evidence.

### Task 7.1: Feature Flag And Tenant Rollout

- **Location**:
  - runtime settings/config
  - tenant settings
  - tests
- **Description**: Gate Phase 38 OpenRouter native tool orchestration behind a
  tenant/runtime flag so staging can enable it for selected tenants before
  making it default.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Existing planned-answer runtime can be restored quickly.
  - Flag state is visible in admin/audit metadata.
- **Validation**:
  - Settings tests and manual admin check.

### Task 7.2: Deploy Staging

- **Location**:
  - deployment docs/scripts
- **Description**: Commit, deploy staging, run migrations if needed, and verify
  health.
- **Dependencies**: Task 7.1 and local gates.
- **Acceptance Criteria**:
  - Staging `/up` is healthy.
  - Tenant setting is configured for OpenRouter native tool runtime.
- **Validation**:
  - Staging health check.

### Task 7.3: Perform Required Real Widget QA

- **Location**:
  - staging admin/chat audit
- **Description**: Execute the required real widget session against OpenRouter.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - `Hola` turn completes without native tool calls.
  - Product query produces native `search_catalog` tool call.
  - Backend executes tool and captures evidence.
  - Final answer returns strict `assistant_answer`.
  - Admin audit shows documented OpenRouter parameters and native tool path.
  - No invented products appear in final answer.
- **Validation**:
  - Manual widget QA plus admin audit review.

## Testing Strategy

- Unit tests:
  - OpenRouter request builder exact JSON shape.
  - Tool schema serialization.
  - `search_catalog` execution, price filters, ranking, availability, and
    tenant isolation.
  - Structured final answer contract without pseudo-tool fields.
- Runtime tests:
  - Simple no-tool turn.
  - Clarification for ambiguous currency.
  - One-round tool loop.
  - Multi-round bounded tool loop.
  - Max-round exhaustion.
  - Provider fallback while preserving native tool state.
- Admin tests:
  - Attempt metadata and provider path event display.
  - Sanitized prompt/tool evidence manifests.
- Quality gates:
  - Focused tests while developing.
  - `mix quality.agent`.
  - `mix precommit`.
- Staging QA:
  - Required OpenRouter real widget two-turn session.
  - Optional Cerebras parity smoke only if runtime changes affect Cerebras.

## Implementation And Staging QA Closeout

Completed implementation commits:

- `63e403b` - Implement Phase 38 native OpenRouter tool orchestration.
- `6e62534` - Fix OpenRouter native tool admission.
- `c009b9d` - Clarify grounded final answer selection policy.
- `57c72e9` - Omit native final tool choice without tools.

Validation completed before closeout:

- Focused runtime, request-builder, prompt-builder, and audit tests passed.
- `mix quality.agent` passed with existing size warnings only.
- `mix precommit` passed with `530 tests, 0 failures`.
- Staging deployed at commit `57c72e9`; `/up` returned healthy.
- Required OpenRouter widget-path QA passed in session
  `chat_sess_JarEidvedUNWyXXLZwSQhDBs`.

Staging QA evidence:

- Turn 1: `Hola` completed through the OpenRouter native tool-orchestrator
  path without native tool calls.
- Turn 2: a product query for `Camisa oxford manga larga` requested native
  `search_catalog`, executed backend catalog/live-facts evidence collection,
  and returned a strict final structured answer grounded in product
  `spree_product_2` / SKU `DEMO-ROP-002`.
- Attempt chain `767-771` showed native tool orchestration followed by strict
  final-answer fallback. Attempt `770` failed with a provider
  `missing_message_content` contract failure; attempt `771` succeeded through
  the OpenRouter fallback candidate.

Provider/request-shape findings captured during staging:

- OpenRouter admitted `tools + tool_choice:auto` for
  `openai/gpt-oss-120b`.
- OpenRouter rejected the same route when `parallel_tool_calls:false` was
  present, so the runtime omits that parameter for native tool attempts unless
  a future admission probe proves it safe for a route.
- Final-answer attempts degraded when sending `tool_choice:none` without a
  `tools` array, so native final-answer requests now omit `tool_choice` and
  still enforce strict output through `response_format` plus
  `structured_outputs:true`.

## Potential Risks And Gotchas

- `tool_choice:none` without a `tools` array may not be accepted by every
  OpenRouter provider. Mitigation: probe/admit before runtime use and omit it
  when degraded.
- `parallel_tool_calls:false` may reduce eligible provider paths or trigger
  provider-specific rejection. Mitigation: probe before enabling and keep it
  route-configurable.
- Native tool loops can increase token usage. Mitigation: compact
  tool-orchestrator prompts, default max rounds to `3`, and show round/token
  counts in admin.
- Moving price filters into tool arguments improves architecture but still
  requires model judgment for ambiguous currency. Mitigation: prompt and tool
  descriptions require clarification before tool calls when currency cannot be
  inferred safely; backend rejects unsafe ambiguous filters.
- Removing pseudo-tool schema fields changes existing tests and possibly
  Cerebras behavior. Mitigation: OpenRouter-first path plus minimal Cerebras
  compatibility branch.
- OpenRouter model/provider metadata can claim support but still fail at
  runtime. Mitigation: request-shape probes, provider path events, and
  candidate fallback remain mandatory.
- Tool result messages can leak too much context if dumped raw. Mitigation:
  compact XML-wrapped JSON evidence contracts and seven-day retention.

## Rollback Plan

- Keep the existing planned-answer runtime behind a feature flag until staging
  QA passes.
- If OpenRouter native tool orchestration fails, disable the tenant/runtime flag
  and return to Phase 37 strict planner/server-tool/final-answer behavior.
- If only a parameter shape fails, disable that parameter admission:
  - omit `tool_choice:none` on final answer
  - omit `parallel_tool_calls:false`
  - keep `structured_outputs:true` only where accepted
- If `search_catalog` produces poor evidence, revert OpenRouter tool list to
  existing `search_products` compatibility while preserving backend code for
  later iteration.
