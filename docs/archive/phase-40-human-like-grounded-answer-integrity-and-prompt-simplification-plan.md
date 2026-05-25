# Phase 40: Human-Like Grounded Answer Integrity And Prompt Simplification

**Generated**: 2026-05-25
**Estimated Complexity**: High
**Status**: Complete

## Completion Notes

- Implemented strict native orchestration stop schema for OpenRouter tool
  attempts, with `tools + tool_choice:auto + response_format json_schema +
  structured_outputs:true`.
- Preserved `tool_calls` as the highest-priority executable signal even when
  content is present.
- Added a bounded retry guard for catalog/recommendation stops that need tool
  evidence but return no `tool_calls`; retry forces `search_catalog` once.
- Consolidated final-answer grounding into a single XML+JSON
  `grounding_context` layer.
- Removed backend answer replacement for valid final `answer_text`; invalid
  contracts retry instead.
- Hardened vague price-language handling so "economico", "barato", "premium",
  and similar terms affect query/ranking but do not create numeric filters.
- Validated selected product cards against tenant catalog identity before
  rendering.
- Deployed to staging and passed a four-turn OpenRouter real widget QA on
  `openrouter/openai/gpt-oss-120b`.

## Overview

Phase 40 hardens the Phase 38/39 OpenRouter-native runtime so the model owns the
customer-facing answer text while the backend remains responsible for request
contracts, retries, tenant-safe product-card validation, audit clarity, and
provider/runtime integrity.

The target behavior is:

1. Vague price language such as "economico", "barato", "premium", or "mejor
   valor" changes semantic search/ranking only. It must not create numeric price
   filters unless the user provides an amount or an explicit tenant-configured
   price policy exists.
2. The backend must never replace a valid final `answer_text` produced by the
   LLM. If the provider response is blank, invalid, missing required fields, or
   violates the structured contract, the runtime retries through the existing
   deterministic retry workflow instead of writing a mechanical fallback answer.
3. Product cards are rendered from validated tenant catalog products selected
   by the final structured JSON. Invalid selected products are rejected or cause
   a contract retry according to the final-answer mode; product facts rendered
   in cards come from the backend catalog/live facts, not free model text.
4. The final answer prompt uses one clear grounding layer instead of redundant
   `tools_evidence` plus `semantic_tool_context` layers. XML separates prompt
   sections, JSON carries exact data, and all non-JSON instruction lines use
   consistent `-` bullets.
5. Native OpenRouter tool attempts should use the same strict structured-output
   discipline when the route is admitted: `tools`, `tool_choice:auto`,
   strict `response_format.type:"json_schema"`, and
   `structured_outputs:true`. When `finish_reason` is `tool_calls`, the backend
   follows `message.tool_calls` and treats schema content as optional/ignored.
   When `finish_reason` is `stop`, `message.content` must validate against the
   compact orchestration schema.

This phase does not add cart, checkout, order mutation, product mutation,
support handoff, browser-exposed provider credentials, custom safety classifiers,
regex filtering of model outputs, or permanent transcript storage.

## External Documentation Reviewed

- OpenRouter API Parameters:
  `https://openrouter.ai/docs/api/reference/parameters`
  - `response_format.type:"json_schema"` constrains `message.content` when the
    model responds with content.
  - `structured_outputs` applies when the model can return structured outputs
    using `response_format` `json_schema`.
  - `tools`, `tool_choice`, and `parallel_tool_calls` are top-level chat
    parameters for native tool use.
- OpenRouter Structured Outputs:
  `https://openrouter.ai/docs/guides/features/structured-outputs`
  - Strict final schemas use `response_format.type:"json_schema"` with
    `json_schema.strict:true`.
  - `require_parameters:true` should be used in provider preferences for routes
    that must support the requested parameters.
- OpenRouter Tool Calling:
  `https://openrouter.ai/docs/guides/features/tool-calling`
  - The model suggests tool calls; the application executes tools and sends tool
    results back to the model.
  - Tool loops can be sequential with `parallel_tool_calls:false` when admitted.
- OpenRouter Provider Routing:
  `https://openrouter.ai/docs/guides/routing/provider-selection/`
  - Provider policies such as `require_parameters`, `data_collection`, fallback
    behavior, and provider sorting are per request and should remain visible in
    audit metadata.

## Confirmed Product Decisions

- OpenRouter is the primary production provider path for this phase.
- Search vague price intent normally and rank cheaper/premium options without a
  numeric price filter. Ask for budget only if the retrieved evidence is too
  broad or insufficient to answer usefully.
- Preserve valid LLM-authored `answer_text` exactly.
- Retry invalid provider responses instead of writing backend-composed
  mechanical answer text.
- Treat unsafe responses narrowly for now: provider/guardrail failure,
  structured-contract failure, blank response, missing required fields, or
  tenant/product validation failure. Do not add broad custom safety filtering.
- Keep selected-product validation, because it is render-contract validation and
  tenant safety, not answer rewriting.
- Render product cards when selected products validate against tenant catalog
  identity. Reject invalid selected products and record audit diagnostics.
- Keep sanitized native tool-loop assessment for seven-day audit visibility, but
  never treat it as direct user-facing wording.
- Use one compact strict orchestration schema for both `tool_orchestrator` and
  `native_tool_loop` stop responses. Tool-call responses may have blank content
  and are driven by `message.tool_calls`.
- Admit `tools + tool_choice:auto + strict json_schema + structured_outputs:true`
  per OpenRouter route before enabling the structured native-tool path.
- Include admin audit wording cleanup when it stays small and directly reduces
  QA confusion.
- Required manual QA should be a four-turn OpenRouter widget session.

## Target Workflow

1. `tool_orchestrator` receives compact tenant context, recent transcript,
   current user turn, native read-only tools, and the strict orchestration stop
   schema when the selected OpenRouter route is admitted for the combined
   request shape.
2. If `tool_orchestrator.finish_reason` is `tool_calls`, the backend ignores
   blank/optional content and executes the native tool calls.
3. If `tool_orchestrator.finish_reason` is `stop`, the backend validates the
   orchestration schema. `answer_now` may complete simple turns immediately;
   catalog turns normally continue to final answer with the structured
   orchestration state.
4. The backend executes tools server-side, applies tenant scoping, and builds a
   grounded catalog/tool result snapshot.
5. `native_tool_loop` receives tool results with the same strict orchestration
   stop schema. `tool_calls` means execute another round within the tenant
   limit; `stop` means validate schema content as internal evidence assessment.
6. The backend stores the sanitized structured tool assessment for audit only.
7. `final_answer` receives the single consolidated grounding context and returns
   strict `assistant_answer` JSON.
8. The backend validates the final JSON contract and selected product IDs. It
   does not rewrite valid `answer_text`.
9. If validation fails, the runtime uses the configured retry budget. If retries
   are exhausted, the widget receives the existing retry/failure behavior.
10. If selected products validate, cards render from backend product facts. If no
    product should be rendered, the model-authored `answer_text` is still shown.

## Native Orchestration Stop Schema

`tool_orchestrator` and `native_tool_loop` share one compact strict schema for
`finish_reason=stop` content. The schema is not the final customer answer
contract; it is internal routing and evidence guidance.

Required fields:

- `turn_action`: enum
  `answer_now | needs_final_answer | needs_clarification | tool_assessment`.
- `answer_text`: Spanish plain text for `answer_now` or simple clarification
  cases; empty string is allowed when the next step is final answer.
- `evidence_status`: enum `unknown | sufficient | partial | insufficient`.
- `recommendation_intent`: enum
  `none | recommend | compare | clarify | answer_simple`.
- `semantic_fit`: enum `unknown | strong | weak | none`.
- `missing_information`: array of short internal keys such as
  `budget_currency`, `recipient`, `product_type`, or `use_case`.
- `final_answer_guidance`: concise Spanish guidance for the final-answer
  attempt; not directly user-facing.
- `should_answer_with_products`: boolean.

Runtime interpretation:

- `finish_reason=tool_calls`: execute `message.tool_calls`; ignore blank or
  missing schema content.
- `finish_reason=stop`: validate this schema and store it as bounded
  orchestration/tool-loop assessment.
- `turn_action=answer_now`: may complete simple non-catalog turns immediately.
- Catalog/recommendation turns should normally pass the schema into final answer
  rather than using it as customer-facing copy.

## Sprint 1: Request Contract And Retry Semantics

**Goal**: Make the allowed OpenRouter request shapes and retry boundaries
explicit before changing prompts or final presentation.

**Demo/Validation**:

- Focused tests show exact request JSON for tool, loop, and final attempts.
- Invalid final-answer contracts retry and do not persist backend-authored
  fallback text.

### Task 1.1: Document And Test Current OpenRouter Attempt Shapes

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - new or existing orchestration schema module under `lib/chatbot_hub_ve/chat/`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- **Description**: Add a request-shape matrix covering `tool_orchestrator`,
  `native_tool_loop`, and `final_answer`, including the compact strict
  orchestration schema used by native stop responses.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Admitted native tool attempts send `tools`, `tool_choice:auto`, strict
    orchestration `response_format.type:"json_schema"`,
    `json_schema.strict:true`, `structured_outputs:true`, provider policy,
    reasoning policy, and `stream:false`.
  - Native tool attempts keep `parallel_tool_calls:false` only when admitted for
    the selected route.
  - Final attempts send strict `response_format.type:"json_schema"`,
    final-answer `json_schema.strict:true`, `structured_outputs:true`,
    provider policy, and `stream:false`.
  - Metadata records whether `response_format`, `structured_outputs`,
    `tools`, `tool_choice`, `parallel_tool_calls`, schema name/hash, and
    provider policy were sent.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
  - Native and final phase focused tests.

### Task 1.2: Admit Strict Structured Native Tool Attempts

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_capability_probe.ex`
  - `lib/mix/tasks/openrouter.capability_probe.ex`
  - `test/chatbot_hub_ve/operations/open_router_capability_probe_test.exs`
- **Description**: Add live/admission probes for
  `tools + tool_choice:auto + strict orchestration json_schema +
  structured_outputs:true`, including both tool-call and no-tool stop paths.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Probe accepts tool-call responses when `finish_reason=tool_calls` and
    `message.tool_calls` is valid, even if `message.content` is blank/null.
  - Probe accepts stop responses only when `finish_reason=stop` and
    `message.content` validates against the orchestration schema.
  - Probe rejects/degrades providers that suppress tool calls, ignore the
    schema on stop responses, reject `structured_outputs:true`, reject
    `response_format`, or return missing content on stop.
  - Runtime does not enable strict structured native tool attempts unless the
    configured OpenRouter route is admitted for this exact combined shape.
- **Validation**:
  - Probe tests with admitted, rejected, and degraded mocked responses.
  - Optional capped live probe before runtime enablement.

### Task 1.3: Enforce OpenRouter Provider Admission Filters

- **Location**:
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `config/config.exs`
  - `config/runtime.exs`
  - related route/model tests
- **Description**: Ensure OpenRouter route preparation only uses model/provider
  paths that accept the required combined native-tool parameters.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - OpenRouter provider policy keeps `require_parameters:true` for strict
    native-tool and final-answer attempts.
  - Structured native-tool attempts require model capabilities for `tools`,
    `tool_choice`, `response_format`, and `structured_outputs`.
  - Provider filtering can require admitted combinations for:
    `tools + tool_choice:auto + response_format.json_schema +
    structured_outputs:true`, and optionally `parallel_tool_calls:false`.
  - If the primary model/provider path is not admitted for the combined shape,
    the runtime falls back to an admitted model/provider route or disables
    structured native tools for that route instead of sending an unsupported
    request.
  - Attempt metadata records the admission mode and provider strategy used.
- **Validation**:
  - Model catalog, route catalog, and attempt runner tests.
  - Probe fixtures proving admitted and rejected provider combinations.

### Task 1.4: Define Retry-Only Contract Failures

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/llm/error.ex`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- **Description**: Codify failures that must retry instead of generating
  backend-visible fallback text.
- **Dependencies**: Tasks 1.1 and 1.3.
- **Acceptance Criteria**:
  - `blank_answer_text`, invalid JSON/schema, missing required fields, provider
    guardrail failure, invalid native orchestration stop schema, and
    selected-product contract failure trigger retry while budget remains.
  - Native `finish_reason=tool_calls` with valid `message.tool_calls` does not
    fail only because content/schema is blank.
  - Native `finish_reason=stop` with invalid or blank schema content fails and
    retries while budget remains.
  - Exhausted retry budget uses the existing widget retry/failure path.
  - No backend-composed assistant message is appended for these failures.
- **Validation**:
  - Focused retry tests for each failure category.

## Sprint 2: Vague Price Intent And Catalog Search Semantics

**Goal**: Prevent vague price language from over-filtering RAG while preserving
price/ranking intent.

**Demo/Validation**:

- A query like `Necesito un regalo util y economico disponible` retrieves and
  ranks catalog candidates without inventing `lte 20000 VES` or any other
  numeric threshold.

### Task 2.1: Tighten `search_catalog` Price Tool Semantics

- **Location**:
  - `lib/chatbot_hub_ve/llm/tools.ex`
  - `test/chatbot_hub_ve/llm/tools_test.exs`
- **Description**: Update the native tool schema descriptions so vague budget
  adjectives map to `ranking_strategy`, not `price_filter`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Tool descriptions say numeric filters require an explicit amount or a
    tenant-configured numeric budget policy.
  - Vague budget words may use `cheapest`, `best_value`, or
    `most_expensive`, depending on intent.
  - Ambiguous numeric amount without currency still asks clarification before
    filtering.
- **Validation**:
  - Tool schema serialization tests.

### Task 2.2: Guard Native Price Filter Normalization

- **Location**:
  - `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`
  - `test/chatbot_hub_ve/llm/tool_plan_executor_test.exs`
- **Description**: Normalize or reject numeric price filters that were not
  supported by explicit user amount/currency context or tenant config.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Vague economic/premium intent never applies `lt`, `lte`, `gt`, `gte`,
    `eq`, or `between` by itself.
  - Explicit examples such as `menos de 15 USD` still filter by price.
  - Ambiguous examples such as `menos de 15` still request currency
    clarification.
  - Ranking remains available without numeric filtering.
- **Validation**:
  - Focused tests for vague price, explicit USD/VES, ambiguous amount, and
    tenant-scoped catalog isolation.

### Task 2.3: Update Evidence Counters For Filtered Retrieval

- **Location**:
  - `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `lib/chatbot_hub_ve/chat/runtime/tool_chain_summary.ex`
  - related tests
- **Description**: Rename or duplicate confusing counts so audit clearly
  separates raw retrieval from usable matches.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Evidence exposes `retrieved_candidate_count`, `usable_match_count`, and
    `filtered_out_count`.
  - Existing legacy keys remain only if needed for compatibility and are not
    emphasized in admin UI.
  - `tool_result_count` does not imply usable recommendations after filters.
- **Validation**:
  - Evidence contract and tool-chain summary tests.

## Sprint 3: Prompt Duty Cleanup And Grounding Context Consolidation

**Goal**: Make prompt layers easier for the model to follow and easier for
admins to audit.

**Demo/Validation**:

- Final prompt manifests show one consolidated grounding context, no duplicated
  evidence policy, and consistent bullet formatting outside JSON blocks.

### Task 3.1: Define One Final Grounding Context Contract

- **Location**:
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/evidence_contract_test.exs`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Replace separate `tools_evidence` and
  `semantic_tool_context` final prompt layers with one bounded
  `<grounding_context>` containing JSON sub-objects.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Grounding JSON includes catalog evidence, tool process summary, sanitized
    structured orchestration/tool-loop assessment, evidence status,
    limitations, and count fields.
  - Product facts remain in catalog/product sub-objects only.
  - Tool-loop assessment is labeled audit/advisory and not customer-facing.
  - No markdown code fences are used.
- **Validation**:
  - Prompt builder tests and prompt manifest snapshots/assertions.

### Task 3.2: Standardize XML Plus JSON Plus Bullet Instructions

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`
  - related prompt tests
- **Description**: Make every non-JSON instruction line inside model-facing
  system prompt sections start with `-`.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - JSON payloads remain raw JSON and are not converted to bullets.
  - XML tag names and JSON keys remain internal English identifiers.
  - Spanish instruction/body content remains clear and natural.
  - Prompt tests assert no accidental markdown code fences or duplicated policy
    sections.
- **Validation**:
  - Prompt-focused tests.

### Task 3.3: Reassign Prompt Duties By Attempt Kind

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Make each attempt kind responsible for one clear job.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - `tool_orchestrator` decides simple response versus native tools.
  - `tool_orchestrator` and `native_tool_loop` use the same strict
    orchestration stop schema when the selected OpenRouter route is admitted.
  - `native_tool_loop` evaluates whether more tools are useful and produces
    internal structured assessment only.
  - `final_answer` writes the customer-facing response from strict JSON.
  - No native-loop prompt asks for final customer wording on catalog turns.
- **Validation**:
  - Prompt assertions and runtime characterization tests.

## Sprint 4: Final Answer Integrity And Product Card Validation

**Goal**: Preserve LLM-authored final `answer_text` while keeping product cards
tenant-safe and grounded in backend product facts.

**Demo/Validation**:

- A valid friendly clarification remains exactly the stored assistant response.
- Product cards render only for selected products that validate.

### Task 4.1: Remove Deterministic `answer_text` Replacement

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- **Description**: Stop replacing valid final-answer content for insufficient,
  partial, or sufficient evidence paths.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - `normalize_response/2` returns the LLM-authored `answer_text` when the final
    schema is valid.
  - The backend no longer renders generic product recommendation sentences from
    evidence as assistant message text.
  - Insufficient evidence with a friendly clarification stays friendly.
  - Existing retry path handles blank/invalid contract failures.
- **Validation**:
  - Unit tests covering insufficient, partial, sufficient, blank, invalid JSON,
    and missing-field cases.

### Task 4.2: Validate Selected Products Without Rewriting Text

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/catalog.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
  - catalog/context tests if new query helper is needed
- **Description**: Validate `selected_products` by tenant-safe product identity
  and render cards from backend facts without modifying `answer_text`.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Product IDs/SKUs must resolve to tenant-owned active catalog products before
    cards are rendered.
  - Invalid selected products are rejected and recorded in attempt metadata.
  - If final mode requires product cards but all selected products are invalid,
    the response is treated as a contract failure and retried while budget
    remains.
  - Product-card facts come from backend catalog/live facts.
- **Validation**:
  - Tenant isolation tests.
  - Selected product validation tests for valid, mixed-valid, invalid, and
    cross-tenant IDs.

### Task 4.3: Adjust Final Answer Schema Descriptions

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Update schema descriptions to make the final JSON the model's
  source of customer wording and card-selection intent.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - `answer_text` description says the backend will not rewrite valid text.
  - `selected_products` description says IDs must come from the available
    grounding context and resolve to tenant catalog products.
  - The schema discourages naming product details in text that should appear in
    cards.
- **Validation**:
  - Schema/request builder tests.

## Sprint 5: Admin Audit, Widget QA, And Deployment Handoff

**Goal**: Make Phase 40 behavior visible to operators and prove it through real
OpenRouter widget QA.

**Demo/Validation**:

- Admin audit explains raw retrieved candidates versus usable matches.
- Four-turn OpenRouter widget QA proves simple answer, vague-price search,
  explicit price filter, and invalid/insufficient evidence behavior.

### Task 5.1: Improve Admin Evidence Labels

- **Location**:
  - `lib/chatbot_hub_ve_web/live/admin/chat_audit_live.ex`
  - related HEEx/components if split
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Update admin labels so QA cannot confuse raw retrieval with
  usable product evidence.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Audit UI shows retrieved candidates, usable matches, and filtered out count
    with clear labels.
  - Tool-loop assessment is shown as internal/advisory, not final answer text.
  - Final answer structured JSON and stored assistant response can be compared.
- **Validation**:
  - LiveView/admin tests.

### Task 5.2: Add Evaluation Cases For Human-Like Grounding

- **Location**:
  - `priv/evaluation_cases/*` or existing evaluation fixtures
  - `test/chatbot_hub_ve/operations/assistant_evaluation/*`
- **Description**: Add cases covering vague budget, explicit budget, ambiguous
  amount, and insufficient evidence with friendly clarification.
- **Dependencies**: Sprints 2-4.
- **Acceptance Criteria**:
  - Vague economic prompt does not expect numeric filtering.
  - Explicit `menos de 15 USD` expects price filtering.
  - Ambiguous `menos de 15` expects currency clarification.
  - Insufficient evidence expects friendly model-authored clarification.
- **Validation**:
  - Evaluation-focused tests.

### Task 5.3: Run Full Verification And Four-Turn OpenRouter QA

- **Location**:
  - local test commands
  - staging deployment runbook
  - admin chat audit
- **Description**: Commit, deploy staging, and run the required real widget QA.
- **Dependencies**: Tasks 5.1 and 5.2.
- **Acceptance Criteria**:
  - `mix quality.agent` passes.
  - `mix precommit` passes.
  - Staging deploy completes and `/up` returns healthy.
  - Four-turn OpenRouter widget QA passes:
    1. `Hola` uses the simplest valid path.
    2. `Necesito un regalo util y economico disponible` searches/ranks without
       numeric price filtering and keeps human-like final text.
    3. `Busco algo menos de 15 USD` applies explicit USD price filtering.
    4. `Busco algo menos de 15` asks for currency clarification or otherwise
       avoids unsafe comparison.
  - Native OpenRouter attempts show the admitted combined request shape when
    enabled: `tools=true`, `tool_choice=auto`, `response_format=true`,
    `structured_outputs=true`, and provider `require_parameters=true`.
  - Admin audit shows no valid `answer_text` replacement.
- **Validation**:
  - Local command output.
  - Staging health output.
  - Captured session public IDs and attempt summaries.

## Testing Strategy

- Unit tests:
  - OpenRouter request builder.
  - Strict native orchestration schema validation.
  - Tool schema and tool executor price semantics.
  - Evidence contract and prompt builder.
  - Recommendation presentation and final-answer retry behavior.
- Integration/runtime tests:
  - Native tool orchestrator stop/tool-call paths with combined
    `tools + strict json_schema + structured_outputs:true`.
  - Final answer contract retry paths.
  - Product card validation with tenant isolation.
- Admin tests:
  - Audit labels and structured output visibility.
- Local gates:
  - Focused `mix test` files while developing.
  - `mix quality.agent`.
  - `mix precommit` before staging.
- Staging QA:
  - Four-turn real OpenRouter widget session with admin audit review.

## Potential Risks And Gotchas

- Strict structured output on native tool attempts may conflict with
  tool-calling behavior for some models/providers. Mitigation: probe the exact
  combined shape and keep disabled or route away unless admitted.
- `finish_reason=tool_calls` can legitimately return blank/null content even
  with a response schema. Mitigation: treat valid tool calls as the source of
  truth for tool-call turns and require schema content only on
  `finish_reason=stop`.
- Preserving `answer_text` means the backend will not hide every possible
  free-text hallucination. Mitigation: strict prompt duties, selected-product
  validation, final schema descriptions, QA cases, and no card rendering for
  invalid products.
- Validating selected products against the full tenant catalog can render cards
  for products outside the current evidence window if the model somehow selects
  a valid ID. Mitigation: record whether each selected product came from current
  grounding, and retry when final mode requires grounded recommendations but all
  selections are outside current evidence.
- Removing deterministic answer replacement may expose weaker model phrasing in
  edge cases. Mitigation: retry invalid contracts, keep concise prompt voice
  rules, and validate through live widget QA.
- Renaming evidence counters can break existing tests/admin expectations.
  Mitigation: keep compatibility metadata where needed and update admin labels
  first.

## Rollback Plan

- Revert Phase 40 commits to restore Phase 39 behavior.
- If strict structured native-tool admission causes OpenRouter degradation,
  disable the combined shape for that route and keep tool attempts as
  `tools + tool_choice:auto`.
- If selected-product catalog validation causes unexpected card behavior,
  revert to evidence-only selected product validation while preserving the
  no-`answer_text`-rewrite rule.
- If prompt consolidation regresses answer quality, restore separate prompt
  layers from Phase 39 while keeping the count-label and vague-price fixes.
