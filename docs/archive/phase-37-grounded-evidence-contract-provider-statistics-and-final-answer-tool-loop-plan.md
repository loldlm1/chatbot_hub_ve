# Phase 37: Grounded Evidence Contract, Provider Statistics, And Final Answer Tool Loop

**Generated**: 2026-05-24
**Estimated Complexity**: High
**Status**: Completed and deployed to staging
**Archived**: 2026-05-25

## Execution Checkpoint

- 2026-05-24: Implemented provider path event capture/admin audit,
  OpenRouter capability probes, XML-wrapped catalog evidence, grounded backend
  rendering, OpenRouter `tools + strict response_format` admission, and a
  bounded one-round final-answer tool loop.
- Local quality gates passed:
  - `mix quality.agent`
  - `mix precommit`
- `mix precommit` initially exposed a flaky stream rate-limit test; `mix test
  --failed` passed and the full `mix precommit` rerun passed.
- Committed implementation checkpoint `192ed30` and deployed staging image
  `192ed304fd11cb15144195dd7f2e35efcc92fff9`.
- Staging migration `20260524234524_create_llm_provider_path_events` ran
  successfully and `http://82.39.186.26:34160/up` returned healthy.
- Live widget-path QA completed with tenant settings restored after the run:
  - OpenRouter session `chat_sess_XWHT8k2Vx1_qIAcv6CrLUGnN` proved the
    two-turn production-provider path. The first greeting attempt hit a primary
    OpenRouter receive timeout, then the configured model-fallback candidate
    succeeded. The product recommendation turn completed planner -> tool ->
    answer with attempts `736` and `737`; provider-path events `6` through `9`
    captured the failed primary path, fallback success, and final answer
    success.
  - OpenRouter final-answer attempt `737` sent strict structured output plus
    tools with `response_format_sent=true`, `tools_sent=true`, and
    `parallel_tool_calls_sent=false`. The live model answered from the
    server-side evidence and did not request a second final-tool round; the
    bounded follow-up loop remains covered by local tests for both native tool
    calls and structured `needs_tool` envelopes.
  - Cerebras session `chat_sess_IgaipvvkXokB2BJXK83aFlpo` passed the parity
    two-turn widget path: greeting planner-only, then planner -> tool -> answer
    for the catalog turn with attempts `731`, `732`, and `733`.
  - An earlier OpenRouter QA session
    `chat_sess_gbMtWRZ52CUlu1EbMDcvUGpH` intentionally used QA wording and was
    classified planner-only by the model; it is kept as a prompt-shape finding,
    not as the product recommendation handoff result.
- 2026-05-25 Sprint 8 follow-up completed locally:
  - Normalized planner, final-answer, tenant expertise, memory, recall,
    transcript, summary/compaction, grounding, RAG fallback, OpenRouter
    capability probe, model audit, benchmark, and final-tool follow-up prompts
    to XML section boundaries plus compact JSON payloads where dynamic
    structured state is present.
  - Kept XML tag names and JSON keys in English for code/schema/audit
    stability, while Spanish customer-facing rules, transcript content,
    evidence values, and response-language instructions remain Spanish.
  - Left user-visible assistant answers as plain Spanish text; XML/JSON is only
    an internal prompt-structure convention.
  - Preserved parseable XML-wrapped JSON under prompt-budget pressure by
    pruning bounded evidence/memory payloads instead of slicing rendered
    contracts.
  - Focused prompt/summary/RAG/runtime/admin tests passed:
    `79 tests, 0 failures`.
  - `mix quality.agent` passed.
  - `mix precommit` passed: `524 tests, 0 failures`.

## Overview

Phase 37 hardens the answer-quality boundary found during Phase 36 manual QA:
strict structured output proved the JSON shape, but it did not prove the
assistant used the retrieved catalog evidence as the only source of truth.

The latest staging finding was:

- Tool evidence listed real retrieved products such as `Set baberos x3`,
  `Chips de platano 120 g`, `Combo pasta familiar`, and
  `Espejo moto rosca universal`.
- The final answer returned a valid structured JSON envelope but invented
  souvenir products that were not in evidence.
- Product card rendering was protected because invalid selected products were
  discarded, but the visible `answer_text` still contained unsupported product
  claims.

Phase 37 makes the app, not the model, responsible for final evidence
truthfulness. The target architecture is:

- Store provider/model/backend pass/fail events for statistics and route
  admission.
- Convert tool evidence from markdown-like text to XML-wrapped structured JSON
  with explicit allowed evidence IDs.
- Stop marking semantically weak retrieval as `sufficient` just because products
  were retrieved and filtered by price.
- Change final-answer output from free product claims to evidence-ID selections
  that the backend can validate and render.
- Add a bounded final-answer tool loop only for admitted models/providers, so
  the final phase can ask for one additional server-side tool pass when evidence
  is missing or stale.
- Enable the final-answer tool loop on staging after local tests pass, while
  keeping it bounded and tenant-configurable because the same two user turns can
  produce more than two LLM attempts when the final answer requests a tool.
- Admit the final-answer tool loop for OpenRouter first. Cerebras can remain a
  parity probe path, but the production hardening target is OpenRouter.
- Keep the final-answer tool loop token-efficient: tool-request attempts should
  receive only the minimal decision context, allowed tool contract, and compact
  evidence gap. They must not blindly repeat the full final-answer prompt,
  full transcript, or all rendered evidence unless required for correctness.
- Normalize prompts toward XML sections plus compact JSON payloads so
  instructions, evidence, planner state, transcript, and output contract are
  unambiguous.
- Apply that prompt normalization to every deterministic model-facing prompt
  contract in the current runtime: planner, final answer, compaction/summary,
  tool-result follow-up prompts, and any structured probe/evaluation prompts
  that reuse production chat contracts. Static behavioral rules should remain
  concise natural-language instructions inside XML tags; dynamic state and
  evidence should be compact JSON inside XML tags.

This phase preserves the read-only e-commerce contract. It must not add cart,
checkout, order mutation, product mutation, support handoff, or browser-exposed
provider credentials.

## Current Findings

- Structured outputs are necessary but insufficient. They guarantee parseable
  fields, not factual correctness inside free-text fields.
- `card_mode="none"` currently protects product cards, but `answer_text` can
  still name invented products.
- The final answer schema currently lets the model output arbitrary
  `selected_products`; invalid IDs are downgraded after the model response
  instead of failing the unsupported visible answer.
- `TOOLS_EVIDENCE` is human-readable, but it is not a strong machine contract.
  The model can ignore or reinterpret it.
- The retriever/evidence layer can label semantically poor catalog results as
  `sufficient`; this encourages the final answer to force recommendations.
- The current OpenRouter request builder suppresses tools whenever
  `response_format` is present. Live probes show that is too conservative for
  some models, but enabling it blindly would be unsafe.
- OpenRouter probes on staging found:
  - `openai/gpt-5.4-nano` supports strict `response_format` with hard rules.
  - `openai/gpt-5.4-nano` supports tool calls with `data_collection="deny"`.
  - `openai/gpt-5.4-nano` failed when `require_parameters=true` was combined
    with `parallel_tool_calls=false`; omitting `parallel_tool_calls` allowed the
    request.
  - `openai/gpt-5.4-nano` accepted `tools + strict response_format` after
    omitting `parallel_tool_calls`, but returned a strict JSON
    `insufficient_evidence` answer instead of a tool call.
  - `openai/gpt-oss-120b` accepted `tools + strict response_format` after
    omitting `parallel_tool_calls`, but returned strict JSON with
    `status="needs_tool"` instead of a provider-native tool call.
  - `openai/gpt-oss-120b` accepted `tools` with `require_parameters=true` after
    omitting `parallel_tool_calls` and returned a provider-native tool call.
- Therefore the production design should not assume one provider behavior.
  The backend should support:
  - native `finish_reason=tool_calls`.
  - strict JSON answer envelopes.
  - strict JSON `needs_tool` envelopes that request one app-owned tool pass.

## External Documentation Notes

- OpenRouter structured outputs use `response_format.type=json_schema` with
  `json_schema.strict=true`; OpenRouter recommends
  `provider.require_parameters=true` to ensure the selected endpoint supports
  required request parameters:
  `https://openrouter.ai/docs/guides/features/structured-outputs`.
- OpenRouter tool calling is a multi-step loop: the model suggests a tool call,
  the app executes it, then the app sends the tool result back for a final
  model response. The docs also note that the `tools` parameter must be
  included in tool-result requests so the router can validate the schema:
  `https://openrouter.ai/docs/guides/features/tool-calling`.
- OpenRouter provider routing treats `require_parameters` as a hard admission
  rule. Unsupported request parameters can make an otherwise valid model route
  return no eligible endpoints:
  `https://openrouter.ai/docs/guides/routing/provider-selection`.
- OpenAI structured outputs constrain responses to a schema, while OpenAI
  function calling uses strict tool schemas for reliable argument shape:
  `https://developers.openai.com/api/docs/guides/structured-outputs` and
  `https://developers.openai.com/api/docs/guides/function-calling`.
- Anthropic recommends explicit external-knowledge restriction, permission to
  say "I don't know", citations/grounding, and XML tags to separate
  instructions, context, examples, and inputs:
  `https://platform.claude.com/docs/en/test-and-evaluate/strengthen-guardrails/reduce-hallucinations`
  and
  `https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/claude-prompting-best-practices#structure-prompts-with-xml-tags`.

## Prerequisites

- Phase 36 is deployed and staging is healthy.
- Staging remains the source of truth for provider behavior.
- Keep `mix quality.agent` and `mix precommit` green before deploy.
- Do not store raw provider bodies, raw prompts, raw customer messages,
  credentials, hidden reasoning text, widget tokens, or integration tokens.
- Keep provider probes capped and explicit because they spend live tokens.
- Use direct provider probes before admitting a model/provider parameter
  combination to tenant chat.
- Retain detailed provider path events for 7 days, aligned with
  structured-output audit retention. Longer-lived provider quality statistics
  should come from safe rollups, not permanent per-attempt detail rows.
- Start provider statistics inside the existing chat-audit/admin attempt view.
  Do not add a dedicated provider health page until the audit data proves it is
  worth the extra UI surface.

## Sprint 1: Provider Path Event Audit And Statistics

**Goal**: Persist safe provider/model/backend outcomes so OpenRouter provider
quality can be measured instead of inferred from isolated attempts.

**Demo/Validation**:

- Admin can show provider-path pass/fail counts for recent OpenRouter attempts.
- Latest chat audit shows which model/provider path passed, failed, timed out,
  or returned a contract failure when metadata is available.
- No raw provider response bodies or customer prompts are stored.

### Task 1.1: Add Provider Path Event Schema

- **Location**:
  - `priv/repo/migrations/*_create_llm_provider_path_events.exs`
  - `lib/chatbot_hub_ve/llm/provider_path_event.ex`
  - `lib/chatbot_hub_ve/llm/provider_path_events.ex`
  - `test/chatbot_hub_ve/llm/provider_path_events_test.exs`
- **Description**: Add a tenant-scoped event table for provider path outcomes.
  Store safe operational metadata only: route candidate, provider, requested
  model, returned model, OpenRouter provider name/endpoint id when available,
  request parameter flags, status, failure category, latency, tokens, cost, and
  expiry. Detailed rows should default to 7-day retention.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Events are tenant-scoped and indexed by tenant/date/provider/model/status.
  - Raw prompts, raw outputs, raw reasoning, and credentials cannot be stored.
  - Events expire after 7 days by default without affecting transcript
    retention.
  - Safe daily/provider/model rollups can outlive detailed events when useful.
- **Validation**:
  - Migration review.
  - Context tests for tenant scoping and redaction bounds.

### Task 1.2: Capture Events From Attempt Lifecycle

- **Location**:
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router.ex`
  - `lib/chatbot_hub_ve/llm/provider_response_diagnostics.ex`
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
  - `test/chatbot_hub_ve/llm/providers/open_router_test.exs`
- **Description**: Emit one provider-path event for every terminal LLM attempt.
  Include explicit categories for provider timeout, OpenRouter no-endpoint,
  missing message content, invalid JSON, invalid contract, blank answer, app
  watchdog timeout, and success.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Succeeded and failed attempts both create provider path events.
  - OpenRouter selected provider metadata is copied when available.
  - Missing selected-provider metadata is recorded as `unknown`, not guessed.
  - Retry/fallback attempts create separate events.
- **Validation**:
  - Attempt runner tests for success, timeout, invalid response, and fallback.
  - Provider diagnostics tests with and without `provider_responses`.

### Task 1.3: Add Admin Provider Statistics

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Surface provider path events in admin audit and aggregate
  recent pass/fail statistics by model/provider/failure category inside the
  existing chat audit surface.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Attempt detail shows provider path events.
  - Aggregate view shows failure rate and latency summaries.
  - Admin UI does not expose prompt/output bodies or secrets.
- **Validation**:
  - LiveView tests for safe rendering and tenant scoping.

## Sprint 2: Provider Capability Probe Matrix

**Goal**: Replace assumptions about model/provider support with reproducible
admission probes for strict outputs, tools, reasoning, provider policy, and
OpenRouter routing parameters.

**Demo/Validation**:

- A local/staging operator can run a capped probe matrix for selected models.
- Probe output records whether `tools`, `response_format`, `tools +
  response_format`, `require_parameters`, reasoning, and
  `parallel_tool_calls` are accepted.
- The probe result explains why `parallel_tool_calls=false` should be omitted
  unless admitted for a specific provider path.

### Task 2.1: Add Probe Matrix Operation

- **Location**:
  - `lib/chatbot_hub_ve/operations/open_router_capability_probe.ex`
  - `lib/mix/tasks/openrouter.capability_probe.ex`
  - `test/chatbot_hub_ve/operations/open_router_capability_probe_test.exs`
- **Description**: Add a safe operation and mix task that can probe a model
  with parameter combinations:
  - structured output only.
  - tools only.
  - tools with `require_parameters=true`.
  - tools with and without `parallel_tool_calls=false`.
  - tools plus strict response format.
  - tools plus strict response format plus reasoning.
- **Dependencies**: Sprint 1 optional but useful for persistence.
- **Acceptance Criteria**:
  - Probe never logs API keys, prompt bodies, raw model output, or raw
    reasoning.
  - Probe prints/stores safe summary metadata: HTTP status, error code,
    finish reason, message keys, tool call count, content length, model, and
    provider metadata when available.
  - Probe can be run for `openai/gpt-oss-120b`,
    `openai/gpt-oss-20b`, `openai/gpt-5.4-nano`, and configured fallback
    models.
- **Validation**:
  - Unit tests with mocked provider responses.
  - One capped staging probe run before admission changes.

### Task 2.2: Persist Probe Results And Admission Decisions

- **Location**:
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `config/config.exs`
  - `config/runtime.exs`
  - `test/chatbot_hub_ve/llm/model_catalog_test.exs`
- **Description**: Add explicit capability dimensions for response-format with
  tools, native tool calls, structured `needs_tool` fallback, parallel tool
  parameter support, and reasoning compatibility.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Model catalog can distinguish `tools_supported` from
    `tools_with_response_format_admitted`.
  - `parallel_tool_calls=false` is not sent unless admitted.
  - Admission data can be overridden from runtime config for emergency
    rollback.
- **Validation**:
  - Model catalog and route catalog tests.

## Sprint 3: Evidence Contract V2

**Goal**: Make retrieved tool evidence a strict source-of-truth payload instead
of a markdown-style advisory section.

**Demo/Validation**:

- Prompt manifests show `<catalog_evidence>` and `<planner_state>` sections
  with compact JSON payloads.
- The evidence payload has stable evidence IDs and machine-checkable product
  fields.
- Semantically weak product matches no longer become `evidence_status:
  sufficient`.

### Task 3.1: Define Evidence Contract V2

- **Location**:
  - `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`
  - `lib/chatbot_hub_ve/chat/evidence_contract.ex`
  - `test/chatbot_hub_ve/chat/evidence_contract_test.exs`
- **Description**: Create a contract that renders tool evidence as compact JSON:
  `evidence_status`, `match_status`, `limitations`, `allowed_products`,
  `excluded_products`, `price_filter`, `currency_status`, and stable
  `evidence_id` values such as `P1`.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Every allowed product has `evidence_id`, `external_id`, `sku`, title,
    price/currency fields, availability fields, source, and match quality.
  - Excluded products include safe reason codes, not free-form provider text.
  - Payload size is bounded and redacted.
- **Validation**:
  - Unit tests for payload shape, redaction, truncation, and deterministic IDs.

### Task 3.2: Improve Evidence Sufficiency Classification

- **Location**:
  - `lib/chatbot_hub_ve/llm/tool_plan_executor.ex`
  - `lib/chatbot_hub_ve/rag/*`
  - `test/chatbot_hub_ve/llm/tool_plan_executor_test.exs`
- **Description**: Change `evidence_status` so price-filtered but semantically
  poor matches are not marked sufficient. A product must satisfy the requested
  semantic intent and required evidence, not only budget/availability.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - A souvenir request that retrieves baby products, snacks, or motorbike parts
    returns `insufficient_product_match`.
  - The final answer is expected to say no suitable products were found instead
    of forcing recommendations.
  - Price/budget matches without product-intent match are treated as partial
    or insufficient evidence.
- **Validation**:
  - Regression test based on the latest staging failure shape.

### Task 3.3: Render Evidence With XML Tags And JSON

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Replace markdown-style `TOOLS_EVIDENCE` and
  `planner_state` text with XML-wrapped JSON payloads, for example:
  `<catalog_evidence>{...}</catalog_evidence>` and
  `<planner_state>{...}</planner_state>`.
- **Dependencies**: Tasks 3.1 and 3.2.
- **Acceptance Criteria**:
  - Prompt manifests show evidence JSON without fenced markdown blocks.
  - Instructions, evidence, transcript, and planner state are separated by
    descriptive tags.
  - Existing redaction and token-budget behavior remains bounded.
- **Validation**:
  - Prompt builder tests.
  - Prompt manifest snapshot assertions.

## Sprint 4: Grounded Final Answer Contract And Backend Renderer

**Goal**: Prevent visible product hallucinations by making the final answer
select evidence IDs and letting the backend validate/render product claims.

**Demo/Validation**:

- If the model selects an ID not in evidence, the answer fails contract
  validation or downgrades to a grounded no-product response.
- Visible recommendations use only backend-rendered product identities from
  evidence.
- Invented product names in model text cannot reach the user for product
  recommendation turns.
- Product names, prices, currencies, availability, and card identities shown to
  the user are rendered by the backend from validated evidence, not copied from
  model-authored product prose.
- First implementation uses a fixed concise backend template for product
  recommendation text so QA starts from deterministic, low-risk copy.

### Task 4.1: Define Final Answer Contract V2

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Replace free-form selected products with evidence-ID
  selections. The schema should support:
  - `answer_mode`: `recommend_products`, `no_suitable_products`,
    `needs_clarification`, `policy_or_store_answer`, `cannot_answer_safely`.
  - `selected_evidence_ids`: bounded array, ideally per-request enum when the
    provider supports dynamic schemas.
  - `customer_message`: short, non-product-name prose or no-product
    explanation.
  - `reason_codes`: enum values such as `under_budget`, `available`,
    `close_match`, `insufficient_product_match`.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Product card identity comes from evidence IDs, not model-authored
    external IDs.
  - Product names, prices, currencies, and availability are not accepted from
    model-authored text for recommendation turns.
  - Contract supports no-product and clarification answers without inventing
    products.
  - Legacy response format remains supported behind a compatibility path until
    rollout is complete.
- **Validation**:
  - Unit tests for valid selections, invalid selections, empty evidence,
    insufficient evidence, and legacy compatibility.

### Task 4.2: Add Backend Product Recommendation Renderer

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_renderer.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat/recommendation_renderer_test.exs`
- **Description**: Render product cards and visible recommendation snippets
  from evidence. The model can choose evidence IDs and high-level reason codes,
  but product names, prices, currencies, and availability are copied from
  evidence by the backend. Start with a fixed concise template rather than a
  model-authored product prose template.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Model-authored product names are not trusted.
  - Backend-rendered snippets are the canonical source for product facts in the
    visible answer.
  - Backend rendering can produce concise user-visible text from selected
    evidence.
  - The first shipped template is deterministic and concise.
  - No-product responses are natural and specific about the limitation.
- **Validation**:
  - Tests proving invented products cannot appear in final visible messages.

### Task 4.3: Fail Or Retry Unsupported Visible Claims

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/llm/error.ex`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
- **Description**: If the model returns unsupported evidence IDs, mismatched
  answer mode, or a visible message that violates the contract, mark the attempt
  as `grounding_contract_failure` and consume the existing response retry
  budget if configured.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Unsupported selected products fail before user-visible persistence.
  - Retry metadata explains the contract failure safely.
  - Exhausted retry budget returns a grounded fallback, not an invented answer.
- **Validation**:
  - Runtime tests for failure, retry, and fallback.

## Sprint 5: Bounded Final Answer Tool Loop

**Goal**: Allow the final-answer model to request one additional server-side
tool pass when evidence is insufficient, without making the widget workflow
unbounded or ambiguous.

**Demo/Validation**:

- For admitted OpenRouter models, the final answer phase can return either a
  strict answer or a bounded tool request.
- The app executes at most the configured number of final-answer tool
  iterations, then asks the model for a strict final answer with the tool
  result included.
- If the model requests tools repeatedly or requests an unknown tool, the app
  fails safely.
- Staging enables `admitted_routes_only` after local tests pass so live QA can
  prove the final-answer tool path before production use.
- OpenRouter is admitted first. Cerebras can be probed later, but it does not
  block OpenRouter production hardening.
- The tool-request LLM attempt uses a reduced prompt budget and does not resend
  full context unless a specific test proves the context is necessary.

### Task 5.1: Add Final Answer Tool Loop Contract

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_tool_loop.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_tool_prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_tool_loop_test.exs`
- **Description**: Support two provider response styles:
  - native `finish_reason=tool_calls`.
  - strict JSON envelope with `answer_mode="needs_tool"` or
    `status="needs_tool"` and a tool request payload.
  Build a reduced tool-request prompt that includes only:
  - the latest user intent or normalized query.
  - the evidence gap/reason the final answer cannot be grounded.
  - the allowed read-only tool schema.
  - minimal planner state needed to choose arguments.
  It should not include full recent transcript, full tenant expertise, or full
  evidence payload by default.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Default max iterations is small, initially `1`.
  - Only read-only existing tools are allowed.
  - Tool results are added as evidence JSON and prompt manifest layers.
  - The loop never exposes tool internals to the widget client.
  - Tool-request prompt token estimate is materially smaller than the full
    final-answer prompt and is recorded in the attempt manifest.
- **Validation**:
  - Unit tests for native tool call, structured tool request, unknown tool,
    loop exhaustion, and successful final answer.

### Task 5.2: Admit Tools With Structured Outputs Per Model

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Allow `tools` and `response_format` together only when the
  route is admitted. Omit `parallel_tool_calls` unless a probe admits it for
  that route; enforce single-tool execution in the app instead. Admit
  OpenRouter first.
- **Dependencies**: Sprint 2 and Task 5.1.
- **Acceptance Criteria**:
  - Existing planner/final answer behavior remains unchanged unless the
    feature flag or tenant setting is enabled.
  - `parallel_tool_calls=false` is not sent by default.
  - Request metadata records whether final-answer tools were enabled.
- **Validation**:
  - Request builder tests for admitted and non-admitted routes.

### Task 5.3: Add Tenant/Admin Controls

- **Location**:
  - `priv/repo/migrations/*_add_final_answer_tool_loop_settings.exs`
  - `lib/chatbot_hub_ve/widget/settings.ex`
  - `lib/chatbot_hub_ve_web/live/admin/tenants_live/show.ex`
  - `test/chatbot_hub_ve/widget_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/tenants_live_test.exs`
- **Description**: Add safe controls for final-answer tool loop mode:
  `disabled`, `admitted_routes_only`, and a bounded iteration count.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Default for production remains disabled until staging QA passes.
  - Staging can enable `admitted_routes_only` immediately after local tests
    pass.
  - Admin explains this can add extra LLM attempts and tool executions.
  - Admin explains the loop uses reduced tool-request prompts to control token
    cost.
  - Tenant settings are validated and capped.
- **Validation**:
  - Settings and LiveView tests.

## Sprint 6: Prompt Contract Normalization

**Goal**: Make system prompts and dynamic context easier for models to parse by
using consistent XML sections and compact JSON payloads.

**Demo/Validation**:

- Planner and final answer manifests show consistent layer tags.
- No dynamic layer uses fenced markdown JSON.
- The visible answer contract remains plain Spanish text.
- All deterministic model-facing prompt contracts follow one structure:
  XML-delimited sections for instructions and compact JSON payloads for
  structured state/evidence.

### Task 6.1: Normalize Prompt Sections

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Restructure planner and final prompts into consistent XML
  sections such as `<role>`, `<rules>`, `<evidence_policy>`,
  `<output_policy>`, `<catalog_evidence>`, `<planner_state>`,
  `<recent_transcript>`, and `<latest_user_message>`.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Dynamic JSON is embedded as raw compact JSON inside descriptive XML tags.
  - Prompt wording stays generalized and does not bake in narrow examples.
  - Prompt manifests remain safe and redacted.
- **Validation**:
  - Prompt builder tests and safe manifest review.

### Task 6.2: Normalize Compaction, Evaluation, And Probe Prompts

- **Location**:
  - `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/*`
  - `lib/mix/tasks/assistant.structured_probe.ex`
  - tests under `test/chatbot_hub_ve/chat/` and
    `test/chatbot_hub_ve/operations/`
- **Description**: Apply the same XML-section and compact-JSON convention to
  deterministic model-facing prompts outside the live planner/final-answer
  request path. Keep prose rules natural and generalized; convert only
  structured dynamic state, examples, evidence, and schemas into tagged JSON
  payloads where useful.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Summary/compaction prompts use the same section naming style as live chat.
  - Evaluation/probe prompts do not teach a conflicting markdown convention.
  - Prompt preview/audit still stays redacted and bounded.
- **Validation**:
  - Existing summary/evaluation/probe tests.
  - Prompt manifest review.

### Task 6.3: Remove Conflicting Markdown And Tool Language

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/llm/tools.ex`
  - tests under `test/chatbot_hub_ve/chat/`
- **Description**: Make prompt terminology consistent. Avoid saying the user can
  see tools, and avoid markdown headings where XML/JSON is now the contract.
- **Dependencies**: Tasks 6.1 and 6.2.
- **Acceptance Criteria**:
  - The model sees evidence as source-of-truth data, not a suggestion.
  - Tool availability is described only in internal/provider contexts.
  - User-visible answers remain natural and non-robotic.
- **Validation**:
  - Prompt snapshot tests and manual prompt manifest review.

## Sprint 7: Regression Evaluation And Staging QA

**Goal**: Prove the grounded contract against the exact failure case and the
production provider route before staging handoff.

**Demo/Validation**:

- The souvenir failure case no longer invents products.
- OpenRouter and Cerebras both pass the two-turn widget QA.
- OpenRouter-specific tests cover `gpt-oss-120b` and at least one fallback
  model under admitted request shapes.
- The OpenRouter two-turn widget QA intentionally exercises the final-answer
  tool loop: two user turns are expected, but the second turn may produce more
  than two LLM attempts because the final-answer phase can request one bounded
  tool pass before the strict final answer.
- The QA report includes token counts for the final-answer tool-request attempt
  and confirms it used the reduced prompt path.

### Task 7.1: Add Grounding Regression Cases

- **Location**:
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Add tests based on the latest manual QA failure:
  souvenir/gift request, poor retrieved matches, strict JSON answer with
  invented products, and corrected no-suitable-products behavior.
- **Dependencies**: Sprints 3 through 6.
- **Acceptance Criteria**:
  - Invented product names cannot be persisted or returned.
  - Poor semantic matches produce no-product or clarification answers.
  - Valid evidence IDs render cards correctly.
- **Validation**:
  - Focused ExUnit suites.

### Task 7.2: Run Provider Probe And Widget QA

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - Phase 37 execution notes
- **Description**: Run capped live probes and widget QA:
  - `openai/gpt-oss-120b` tools only.
  - `openai/gpt-oss-120b` tools plus strict response format.
- `openai/gpt-5.4-nano` tools plus strict response format.
  - OpenRouter two-turn widget QA with a prompt that forces the final-answer
    tool loop path.
  - Cerebras parity two-turn widget QA for the shared grounded-answer contract;
    Cerebras final-answer tool-loop admission is optional unless probes show it
    is ready.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Safe QA report records session IDs, attempt IDs, model, route candidate,
    provider path events, token usage, and terminal status only.
  - OpenRouter production route passes without invented products.
  - The final QA report proves which attempt requested the final-answer tool,
    which server-side tool ran, and which strict final answer consumed the
    refreshed evidence.
  - Tool-loop token usage is visibly lower than resending the full final-answer
    context.
  - Any provider that fails an admitted request shape is visible in provider
    statistics.
- **Validation**:
  - Live staging QA.
  - Admin audit review.

### Task 7.3: Final Quality And Deployment Gate

- **Location**:
  - repository root
  - `docs/phase-37-grounded-evidence-contract-provider-statistics-and-final-answer-tool-loop-plan.md`
- **Description**: Run final local quality gates, deploy staging, and document
  safe execution notes.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - `mix quality.agent` passes.
  - `mix precommit` passes.
  - Staging `/up` passes.
  - Phase 37 execution notes capture deployed commit and QA status.
- **Validation**:
  - Local Mix gates.
  - Staging health check.

## Sprint 8: XML And JSON Prompt Contract Normalization Follow-Up

**Goal**: Normalize every deterministic model-facing chat prompt layer to a
consistent XML-section plus compact-JSON payload style. Internal XML tags and
JSON keys stay in English for schema/code/audit stability; natural-language
instructions, evidence values, transcript content, and visible answer
requirements remain Spanish.

**Demo/Validation**:

- Planner, final answer, expertise, memory, recall, summary, transcript,
  grounding, tool evidence, final-tool follow-up, and production probe prompts
  use XML section boundaries instead of Markdown headings.
- Dynamic structured state uses compact JSON payloads inside descriptive XML
  tags.
- No model-facing chat prompt layer teaches fenced markdown JSON as the
  contract.
- User-visible answers remain plain Spanish text, not XML.

### Task 8.1: Convert Core Chat Prompt Contracts

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `lib/chatbot_hub_ve/chat/context_recall.ex`
  - `test/chatbot_hub_ve/chat/*`
- **Description**: Replace Markdown headings in the planner/final-answer
  system prompts and dynamic chat layers with XML tags. Encode expertise,
  memory, recall fragments, planner grounding, planner state, catalog evidence,
  summaries, and recent transcript entries as compact JSON inside English-named
  tags while keeping Spanish values and rules.
- **Dependencies**: Phase 37 Sprint 7.
- **Acceptance Criteria**:
  - Global prompt contracts use tags such as `<assistant_role>`,
    `<mandatory_rules>`, `<planner_judgment>`, and `<output_contract>`.
  - Dynamic layers use tags such as `<assistant_expertise>`,
    `<conversation_memory>`, `<older_context_recall>`,
    `<conversation_summary>`, `<planner_grounding>`, and
    `<recent_transcript_message>`.
  - Prompt builder tests assert XML tags and reject Markdown/fenced JSON drift.
- **Validation**:
  - Focused prompt, expertise, memory, and recall tests.

### Task 8.2: Convert Compaction, RAG, Probe, And Tool Follow-Up Prompts

- **Location**:
  - `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/rag/context.ex`
  - `lib/chatbot_hub_ve/operations/open_router_capability_probe.ex`
  - related tests
- **Description**: Apply the same XML/JSON convention to compaction source
  prompts, RAG fallback prompt text, OpenRouter capability probes, and the
  bounded final-answer tool-result follow-up.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - Compaction prompts pass source messages and previous summaries in XML/JSON.
  - RAG fallback prompt text no longer emits Markdown headings.
  - OpenRouter probes use the same XML-style system contracts as production
    chat.
  - Final-tool result contract remains minimal and strict.
- **Validation**:
  - Focused summary/RAG/runtime/probe tests.

### Task 8.3: Run Local Quality Gate And Document Result

- **Location**:
  - repository root
  - this Phase 37 plan
- **Description**: Run the focused suites first, then the local quality gate
  needed for prompt-contract changes.
- **Dependencies**: Tasks 8.1 and 8.2.
- **Acceptance Criteria**:
  - Focused prompt/summary/runtime suites pass.
  - `mix precommit` passes.
  - Sprint 8 execution notes document what was normalized and any remaining
    non-chat model prompt surfaces intentionally left unchanged.
- **Validation**:
  - Local Mix gates.

## Testing Strategy

- Unit tests:
  - provider path events and statistics.
  - probe matrix result normalization.
  - evidence contract JSON shape.
  - evidence sufficiency classification.
  - final answer evidence-ID validation.
  - backend recommendation rendering.
  - OpenRouter request builder parameter admission.
- Runtime tests:
  - final answer tool loop native tool calls.
  - final answer structured `needs_tool` loop.
  - loop exhaustion and unknown tool safety.
  - grounding contract retry/fallback.
- Admin tests:
  - provider path event rendering.
  - tenant settings for final-answer tool loop.
  - no secret/raw prompt/raw response exposure.
- Live provider validation:
  - capped OpenRouter probe matrix.
  - two-turn widget QA for OpenRouter.
  - two-turn widget QA for Cerebras.
- Final gates:
  - `mix quality.agent`
  - `mix precommit`

## Potential Risks & Gotchas

- `tools + response_format` being accepted does not mean the model will call a
  tool. Live probes showed models can return strict JSON instead. The backend
  must support both native tool calls and structured `needs_tool`.
- Sending `parallel_tool_calls=false` can make OpenRouter return no eligible
  endpoints when `require_parameters=true` is active. App-owned single-tool
  enforcement is safer than sending an unadmitted provider parameter.
- Dynamic per-request JSON schemas with evidence ID enums improve grounding but
  can increase schema processing/cache behavior. Keep schemas small and stable
  where possible.
- Backend rendering improves factuality but may reduce answer style richness.
  Keep the renderer concise and allow the model to provide safe high-level
  phrasing only where it cannot introduce product facts.
- Evidence sufficiency is a product-quality policy, not only a retrieval score.
  The first implementation should be conservative: no recommendation is better
  than an invented or irrelevant recommendation.
- Provider statistics can grow quickly. Use retention and/or daily rollups.
- Tool loops multiply cost and latency. Keep defaults disabled or capped until
  local tests pass, then enable on staging specifically to prove value before
  production use. Use reduced tool-request prompts so the loop does not resend
  full system context, transcript, tenant expertise, and evidence on every
  intermediate attempt.

## Rollback Plan

- Keep the existing Phase 36 planner/final-answer flow behind the default
  settings until Phase 37 staging QA passes.
- Gate final-answer tool loop behind tenant/runtime settings; keep production
  disabled until staging QA passes.
- If evidence contract V2 causes failures, fall back to Evidence V1 rendering
  while preserving provider path statistics.
- If dynamic response schemas cause provider issues, use a stable schema with
  backend validation instead of per-request enums.
- If OpenRouter tool-loop admission regresses, disable final-answer tools for
  OpenRouter and continue using server-side planned tools plus strict final
  answer validation.
- If backend rendering feels too rigid in manual QA, keep backend-rendered
  product facts and tune only the surrounding safe conversational text.
