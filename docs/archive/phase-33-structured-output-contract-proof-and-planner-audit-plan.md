# Phase 33: Structured Output Contract Proof And Planner Audit

**Generated**: 2026-05-22
**Estimated Complexity**: Medium-High
**Status**: Complete
**Archived**: 2026-05-23

## Overview

Phase 33 resolves the core issue surfaced by Phase 32 manual staging QA:
planner and final-answer attempts can still fail with structured-output contract
errors even though strict `response_format` JSON schema is expected to enforce
valid JSON and schema conformance at provider level.

The most important lesson is that the admin audit must prove what the backend
actually sent and what the provider actually accepted. It is not enough to know
that application code can build a strict schema. For every structured-output
attempt, the audit must show a safe request-contract proof:

- structured output was requested
- strict mode was requested
- schema name and schema hash
- provider route/model used
- whether tools were omitted
- whether provider routing required supported parameters
- reasoning parameters sent with the structured request
- provider response/failure category

Phase 33 also fixes audit token confusion from planner-only turns, reduces
planner prompt/schema duplication, and fixes planner tool-query normalization
that allowed `"nil"` to become a search query in staging evidence.

Broad decomposition of `lib/chatbot_hub_ve/chat.ex` is intentionally deferred
to Phase 34. Phase 33 may extract very small modules only where extraction is
needed to prove the provider contract or make audit behavior testable.

## External Documentation Baseline

- Cerebras structured outputs document that `response_format` with
  `json_schema.strict=true` uses constrained decoding and should guarantee valid
  JSON/schema conformance when the schema is supported. It also documents schema
  requirements and that `tools` cannot be used with `response_format`.
- OpenRouter structured outputs document the same `json_schema.strict=true`
  shape for compatible models and recommends `provider.require_parameters=true`
  so routing does not select a provider/model that lacks required parameters.

Sources:

- <https://inference-docs.cerebras.ai/capabilities/structured-outputs>
- <https://openrouter.ai/docs/guides/features/structured-outputs>

## Latest Staging QA Input

The latest manually reviewed staging session showed these safe diagnostics:

- Planner-only greeting turn succeeded with one Cerebras planner attempt and no
  final-answer provider attempt.
- A planner attempt failed with `receive_timeout`.
- A final-answer attempt failed with `contract_failure=blank_answer_text`.
- A planner attempt failed with `contract_failure=invalid_json` even though the
  workflow intended strict structured output.
- A later retry succeeded through planner, server evidence, and final answer.
- One planner/evidence path persisted `tool_plan` query as `"nil"`, causing
  server evidence to search for the wrong query.

Reports and implementation must continue to keep only safe IDs, metadata,
redacted excerpts, hashes, lengths, counts, and provider correlation. Do not
store or copy raw prompts, credentials, tokens, authorization headers, or full
transcripts.

## Goals

- Prove, in admin audit, whether strict structured outputs were actually sent
  for each planner/final-answer request.
- Make Cerebras and OpenRouter structured-output behavior measurable with the
  exact runtime schema and request settings.
- Prevent invalid structured outputs from being hidden under
  `unknown_provider_failure`.
- Remove misleading duplicated token/latency display for planner-only answer
  workflow steps.
- Simplify the planner prompt so the schema owns JSON shape/type rules and the
  prompt owns generalized intent and safety behavior.
- Prevent planner tool plans from using placeholder strings such as `"nil"` as
  retrieval queries.
- Keep the live widget workflow unchanged from the user's perspective except
  for clearer retry/failure behavior and better answers.

## Non-Goals

- Do not perform a broad `chat.ex` decomposition in this phase.
- Do not add cart, checkout, order mutation, product mutation, or support
  handoff behavior.
- Do not add a new tenant-facing workflow selector.
- Do not switch to native provider tool calling for correctness.
- Do not store raw provider request/response bodies, raw prompts, raw customer
  messages, or full transcripts.
- Do not run high-volume live provider QA; Cerebras manual QA must respect the
  5 RPM constraint.

## Phase 34 Boundary

The large `lib/chatbot_hub_ve/chat.ex` module should be addressed after Phase
33, not before it. The reason is practical: Phase 33 is debugging a live
provider contract and audit truthfulness problem. A broad module decomposition
would increase the diff and make it harder to distinguish provider/runtime
failures from refactor regressions.

Phase 33 may extract small modules only where needed around stable seams:

- structured-output request contract proof
- attempt/audit metadata formatting
- planner schema normalization
- workflow-step cost presentation

Phase 34 should then handle behavior-preserving decomposition of `chat.ex` with
characterization tests first.

## Sprint 1: Structured Request Contract Proof

**Goal**: Every structured-output attempt records safe evidence of what the
backend requested from the provider.

**Demo/Validation**:

- Admin attempt rows show whether strict structured output was requested.
- Failed planner/final-answer attempts show schema hash and strict-mode flags.
- No raw prompt or provider request body is stored.

### Task 1.1: Define Safe Structured Contract Metadata

- **Location**:
  - `lib/chatbot_hub_ve/llm/request.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - new focused module if useful, such as
    `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
  - `test/chatbot_hub_ve/llm/`
- **Description**: Define a compact metadata shape derived from
  `response_format` and provider request settings.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Metadata records `structured_output_requested`,
    `structured_output_strict`, `structured_output_schema_name`,
    `structured_output_schema_sha256`, `structured_output_schema_bytes`,
    `structured_output_provider`, and `structured_output_phase`.
  - Metadata records request-shape booleans such as `tools_sent`,
    `response_format_sent`, and `stream`.
  - Metadata records provider-policy facts relevant to strict routing, such as
    OpenRouter `require_parameters`.
  - Metadata records reasoning fields as safe values, not raw prompts.
  - Metadata excludes raw schema bodies when persisted by default; schema hash
    and byte count are enough for audit.
- **Validation**:
  - Unit tests for metadata shape and redaction.
  - Attempts metadata tests proving sensitive keys are still filtered.

### Task 1.2: Attach Contract Metadata At Attempt Start

- **Location**:
  - `lib/chatbot_hub_ve/chat.ex`
  - `lib/chatbot_hub_ve/llm/providers/cerebras/request_builder.ex`
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/chat_response_test.exs`
  - provider request-builder tests
- **Description**: Attach safe structured contract metadata before the provider
  call so both success and failure attempts are auditable.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Planner attempts and final-answer attempts persist strict structured-output
    metadata.
  - Cerebras attempts prove `response_format` was sent and `tools` were omitted
    when structured output is used.
  - OpenRouter attempts prove `provider.require_parameters=true` for live strict
    routes when required.
  - Failure rows keep the same metadata even when provider timeout, invalid
    JSON, or blank answer happens.
- **Validation**:
  - Focused provider request-builder tests.
  - Focused chat workflow tests for failed planner/final-answer attempts.

### Task 1.3: Render Contract Proof In Admin Audit

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Extend the existing diagnostics column with strict
  structured-output proof.
- **Dependencies**: Tasks 1.1 and 1.2.
- **Acceptance Criteria**:
  - Admin can distinguish "strict schema was requested and provider still
    returned invalid JSON" from "strict schema was not requested".
  - Diagnostics remain compact: schema name, short hash, byte count, strict flag,
    `response_format=true`, `tools=false`, provider policy flags.
  - Raw prompt/schema/provider body is not rendered.
- **Validation**:
  - LiveView tests for successful and failed structured-output attempts.
  - Browser smoke for the admin audit page.

## Sprint 2: Provider Conformance Probes

**Goal**: Measure Cerebras and OpenRouter behavior with the exact runtime
planner/final-answer schemas and request settings.

**Demo/Validation**:

- A small live probe can prove whether each route returns schema-valid output
  under strict mode.
- Probe reports are safe to inspect and compare with admin audit attempts.

### Task 2.1: Add Exact-Schema Probe Runner

- **Location**:
  - `lib/mix/tasks/assistant.structured_probe.ex`
  - `lib/chatbot_hub_ve/operations/`
  - `test/mix/tasks/assistant_structured_probe_test.exs`
- **Description**: Add a bounded operator-invoked probe that sends the exact
  planner and final-answer response formats through selected routes.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Supports Cerebras and OpenRouter route IDs.
  - Supports planner schema and final-answer schema probes.
  - Supports a small matrix of request settings, especially reasoning on/off
    for Cerebras and `require_parameters=true` for OpenRouter.
  - Emits safe output: route, schema hash, status, contract failure label,
    latency, token counts, provider correlation, response hash/length.
  - Does not print raw prompt text or raw response content by default.
- **Validation**:
  - Fake-provider tests.
  - Local dry-run mode.

### Task 2.2: Probe Cerebras Structured Output Settings

- **Location**:
  - probe runner
  - `docs/llm-provider-evaluation.md`
  - safe staging report under `/tmp/assistant_evaluation/` if needed
- **Description**: Run bounded staging probes against Cerebras `gpt-oss-120b`
  using the exact planner schema.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Probe includes current setting: strict schema plus current reasoning policy.
  - Probe includes candidate setting: strict schema with reasoning disabled if
    provider behavior suggests reasoning may interfere.
  - Any invalid JSON under proven strict mode is recorded as provider conformance
    failure, not prompt failure.
  - Cerebras 5 RPM limit is respected.
- **Validation**:
  - Staging probe summary.
  - Admin audit cross-check for attempt metadata.

### Task 2.3: Probe OpenRouter Strict Routing

- **Location**:
  - probe runner
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `docs/llm-provider-evaluation.md`
- **Description**: Verify OpenRouter structured outputs with
  `provider.require_parameters=true` and compatible models.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - OpenRouter probe request includes `response_format` and strict schema.
  - Provider policy requires supported parameters for structured-output QA.
  - Probe records selected route/model when available.
  - Models that do not reliably support strict structured outputs are removed
    or demoted from strict live QA.
- **Validation**:
  - Staging probe summary.
  - Request-builder tests for provider policy.

## Sprint 3: Planner Schema And Prompt Cleanup

**Goal**: Make the schema own output shape and make the planner prompt focus on
generalized assistant judgment.

**Demo/Validation**:

- Planner prompt is shorter and no longer repeats JSON/type mechanics already
  present in the schema.
- Planner still returns valid simple-answer, clarification, evidence, and
  cannot-answer decisions in fake-provider tests.

### Task 3.1: Remove Schema-Duplicated Prompt Rules

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Replace field/type/JSON mechanics in `@planner_prompt` with
  generalized planning rules.
- **Dependencies**: Sprint 1 so audit can prove the schema is sent.
- **Acceptance Criteria**:
  - Prompt no longer repeats field names/enums unless a field name is needed to
    explain behavior that cannot live in schema descriptions.
  - Prompt keeps generalized rules: infer intent, ask only useful
    clarifications, do not invent facts, use evidence for catalog claims, stay
    read-only.
  - Prompt avoids overfitting to manual QA phrases.
  - Prompt token estimate decreases or remains justified if unchanged.
- **Validation**:
  - Prompt source tests.
  - Prompt manifest comparison in local tests.

### Task 3.2: Simplify Planner Tool Query Contract

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/evidence_builder.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
  - `test/chatbot_hub_ve/chat_response_test.exs`
- **Description**: Prevent placeholder strings such as `"nil"` from becoming
  search queries. Prefer server-owned query selection from `normalized_query`
  instead of planner-authored tool query text.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Planner tool plan no longer needs a free-form `query` when
    `normalized_query` already exists.
  - `nil`, `null`, empty, and placeholder query strings are treated as absent.
  - Server evidence uses the validated normalized query.
  - Tool audit never shows `query: "nil"` for valid planner decisions.
- **Validation**:
  - Parser tests for placeholder query normalization.
  - Evidence-builder tests for normalized query usage.

### Task 3.3: Revalidate Price And Clarification Schema Semantics

- **Location**:
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `test/chatbot_hub_ve/chat/planner_decision_test.exs`
- **Description**: Ensure schema descriptions remain general but complete for
  ambiguous currency, cannot-answer, and evidence-required decisions.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - No production prompt/schema wording depends on specific examples such as
    one manual QA phrase.
  - Ambiguous currency still becomes planner clarification or server validation
    clarification.
  - `cannot_answer_safely` still requires planner-authored visible text.
- **Validation**:
  - Focused parser tests.
  - Prompt/source review tests where practical.

## Sprint 4: Token And Failure Audit Truthfulness

**Goal**: Make admin audit distinguish workflow steps from provider attempts
and classify contract failures accurately.

**Demo/Validation**:

- Planner-only answer steps show `skipped` or `planner_only` without duplicating
  planner tokens/latency.
- Contract failures show contract-specific categories instead of
  `unknown_provider_failure`.

### Task 4.1: De-Duplicate Planner-Only Token Display

- **Location**:
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_turns_live/show.ex`
  - `lib/chatbot_hub_ve_web/live/admin/chat_sessions_live/show.ex`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Present synthetic planner-only answer steps as skipped
  final-answer provider calls.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Workflow step table can show `answer skipped - planner_only`.
  - Token/latency columns for a skipped answer step show `0`, `-`, or `skipped`
    instead of duplicating the planner attempt cost.
  - Attempt tables still show the real planner attempt cost exactly once.
  - Aggregate usage remains based on attempts, not workflow-step duplication.
- **Validation**:
  - LiveView tests for planner-only turns.
  - Browser smoke for audit readability.

### Task 4.2: Classify Structured Contract Failures

- **Location**:
  - `lib/chatbot_hub_ve/llm/error.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/scoring.ex`
  - tests for LLM errors, attempts, and evaluation scoring
- **Description**: Stop labeling application-level contract failures as
  `unknown_provider_failure`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `contract_failure=invalid_json` maps to `invalid_structured_output`.
  - `contract_failure=blank_answer_text` maps to `blank_structured_answer`.
  - Provider timeouts/rate limits keep provider-specific categories.
  - Evaluation reports keep provider runtime failures separate from contract
    validation failures.
- **Validation**:
  - LLM error tests.
  - Attempt metadata tests.
  - Evaluation scorer tests.

### Task 4.3: Add Admin Contract Failure Drilldown Copy

- **Location**:
  - Admin chat session/turn LiveViews
  - `docs/deployment/staging-runbook.md`
- **Description**: Add concise operator-facing labels that explain what
  `invalid_json`, `blank_answer_text`, and strict contract proof mean.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Admin labels stay technical but clear.
  - No in-app text exposes raw provider payloads or raw prompts.
  - Runbook explains how to inspect failed structured-output attempts during
    manual staging QA.
- **Validation**:
  - LiveView tests.
  - Documentation review.

## Sprint 5: Staging QA And Phase 34 Gate

**Goal**: Prove Phase 33 fixed the contract/audit ambiguity and produce the
input needed for the next refactor phase.

**Demo/Validation**:

- Manual live-widget QA can tell whether a structured failure is provider,
  routing, schema, prompt, or validation related.
- Roadmap clearly gates broad `chat.ex` decomposition to Phase 34.

### Task 5.1: Run Bounded Staging Structured-Output QA

- **Location**:
  - staging environment
  - `docs/llm-provider-evaluation.md`
  - safe reports under `/tmp/assistant_evaluation/`
- **Description**: Run a small set of live widget and structured probe checks.
- **Dependencies**: Sprints 1-4.
- **Acceptance Criteria**:
  - Cerebras QA respects 5 RPM.
  - QA includes simple planner-only turn, clarification turn, catalog/evidence
    turn, and at least one intentional insufficient-evidence turn.
  - QA records strict request proof for every structured attempt.
  - QA records whether invalid JSON recurs when strict proof is present.
- **Validation**:
  - Staging health check.
  - Manual live-widget QA by the user.
  - Safe metadata-only report.

### Task 5.2: Update Provider Route Status

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - provider route config if needed
- **Description**: Promote, keep, demote, or block routes based on measured
  structured-output conformance.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Routes that cannot prove strict structured output are not labeled strict
    approved for planner/final-answer use.
  - Any provider-specific settings required for strict output are documented.
  - Rollback route order is clear.
- **Validation**:
  - Model catalog tests.
  - Staging smoke.

### Task 5.3: Create Phase 34 Chat Runtime Decomposition Plan

- **Location**:
  - new Phase 34 plan
  - `docs/next-integration-roadmap.md`
- **Description**: Use Phase 33 outcomes to define a behavior-preserving
  decomposition of `lib/chatbot_hub_ve/chat.ex`.
- **Dependencies**: Phase 33 staging QA.
- **Acceptance Criteria**:
  - Phase 34 plan starts with characterization tests.
  - Candidate modules are extracted around stable runtime boundaries:
    turn lifecycle, planner workflow, evidence workflow, final-answer workflow,
    compaction, memory, and audit metadata.
  - Phase 34 explicitly removes legacy direct/planned-tool compatibility only
    after tests prove no live tenant/widget path still depends on it.
- **Validation**:
  - Plan review.
  - No runtime code changes in this task.

## Sprint 6: Prompt Evidence Shape And 2xx Truncation Audit

**Goal**: Address the latest manual staging QA finding where strict Cerebras
structured-output requests returned HTTP `200` with `finish_reason=length` and
no assistant `content`, while reducing prompt-layer shapes that may make the
model spend output budget before emitting the required JSON.

**Demo/Validation**:

- Planner and final-answer prompt layers no longer embed fenced JSON blocks.
- Tool evidence and planner state remain machine-readable enough for the model
  but are shorter, ranked, and line-oriented.
- Failed provider-2xx structured responses preserve safe provider usage counts
  and show a specific truncation/no-content failure class.
- Paid OpenRouter `openai/gpt-oss-120b` is probed intentionally because credits
  are available; the result updates route guidance without relying on Free-route
  assumptions.

**Execution Notes**:

- Implemented in commit `d752f88` and deployed to staging on 2026-05-22.
- `mix precommit` passed locally with 462 tests.
- Staging `/up` returned `{"status":"ok","app":"chatbot_hub_ve"}` after deploy.
- Staging Cerebras strict planner and final-answer probes passed with strict
  proof present and tools omitted.
- Staging paid OpenRouter `openai/gpt-oss-120b` planner and final-answer probes
  both failed HTTP 404 `route_admission_failed` with strict proof present,
  tools omitted, and `provider.require_parameters=true`.

### Task 6.1: Replace Fenced JSON Prompt Layers

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Replace fenced JSON in `planner_state` and
  `tools_evidence` with compact line-oriented sections. The schema still owns
  output shape; these layers should give the model validated facts and internal
  planning state without Markdown code blocks.
- **Dependencies**: Sprints 1-5.
- **Acceptance Criteria**:
  - PromptBuilder emits no ````json` fences in planner/final-answer prompt
    layers.
  - `planner_state` preserves completion mode, catalog intent, tool plan,
    price filter, ranking strategy, required evidence, and final effort.
  - `tools_evidence` preserves evidence status, ranking/price basis, limitations
    and up to five ranked product lines with identifiers needed only for
    `selected_products`.
  - The prompt explicitly tells the final answer model not to expose internal
    IDs in visible text while still allowing them in structured card selection.
- **Validation**:
  - PromptBuilder tests for absence of fenced JSON and presence of compact
    evidence/state facts.

### Task 6.2: Preserve Usage For Provider-2xx Parse Failures

- **Location**:
  - `lib/chatbot_hub_ve/llm/provider_response_diagnostics.ex`
  - `lib/chatbot_hub_ve/llm/attempts.ex`
  - provider tests and attempt tests
- **Description**: Extract safe usage from provider bodies before content
  normalization fails, and use it to populate failed attempt token columns.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - A provider response with `usage` but missing assistant content records safe
    input/output token counts in failed attempts.
  - Token metadata remains allowlisted and does not open a path for raw prompts,
    raw response bodies, customer messages, or credentials.
  - Admin token columns can distinguish provider-billed usage from prompt
    manifest estimates.
- **Validation**:
  - Attempt tests for failed provider-2xx usage preservation.
  - Cerebras/OpenRouter provider tests for safe usage diagnostics.

### Task 6.3: Classify Length-No-Content Structured Failures

- **Location**:
  - `lib/chatbot_hub_ve/llm/error.ex`
  - `lib/chatbot_hub_ve/llm/provider_response_diagnostics.ex`
  - `lib/chatbot_hub_ve/admin_operations.ex`
  - admin LiveView tests if labels change
- **Description**: Split `missing_message_content` from the more specific
  `finish_reason=length` case.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - `finish_reason=length` plus missing structured content maps to
    `contract_failure=structured_output_truncated_no_content`.
  - Failure summary maps this to `structured_output_truncated`.
  - Admin diagnostics still show strict proof, finish reason, response shape,
    provider ID, and safe token counts.
- **Validation**:
  - Error category tests.
  - Provider tests for length/no-content classification.

### Task 6.4: Paid OpenRouter Strict Probe

- **Location**:
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
  - `lib/chatbot_hub_ve/llm/model_catalog.ex` only if route status changes
- **Description**: Run bounded paid OpenRouter strict probes for
  `openai/gpt-oss-120b` using the same planner/final-answer schema path. Record
  whether paid routing can satisfy `response_format` strict mode with
  `provider.require_parameters=true`.
- **Dependencies**: Tasks 6.1-6.3.
- **Acceptance Criteria**:
  - Probe result includes safe route, schema hash, strict/request proof, status,
    failure category, provider HTTP status, token counts, and latency.
  - If paid OpenRouter passes, mark route guidance accordingly.
  - If paid OpenRouter fails route admission, keep it rejected and document that
    credits are not enough when no route supports the required parameter set.
- **Validation**:
  - One planner and one final-answer probe at low volume.
  - Staging health check after deploy.

## Sprint 7: OpenRouter Production Route Compatibility And Dual-Provider QA

**Goal**: Make OpenRouter `openai/gpt-oss-120b` work as a first-class
production-capable provider for the same planned-answer workflow that Cerebras
already passes.

**Context**:

- The raw staging probe proved OpenRouter can route and return strict JSON for
  `openai/gpt-oss-120b` when the request uses OpenRouter-compatible
  `max_tokens`.
- The app-level probe still failed route admission because the OpenRouter
  adapter sends `max_completion_tokens`, while the live OpenRouter
  `openai/gpt-oss-120b` endpoint metadata advertises `max_tokens`.
- `provider.require_parameters=true` must remain enabled; the fix is to send
  supported parameters, not to weaken route safety.
- `data_collection: "deny"` is accepted for now.

**Demo/Validation**:

- App-level OpenRouter structured planner and final-answer probes pass with
  `response_format=true`, `strict=true`, `tools=false`, and
  `provider.require_parameters=true`.
- OpenRouter paid route policy does not block future stronger paid models with
  hardcoded zero/low `max_price` ceilings.
- OpenRouter provider policy remains fallback-friendly and includes a
  configurable speed preference for `openai/gpt-oss-120b`.
- Cerebras and OpenRouter each pass a two-turn real workflow QA session:
  planner-only greeting, then planned product/catalog answer.

### Task 7.1: Add OpenRouter Sprint Plan And Guardrails

- **Location**:
  - `docs/archive/phase-33-structured-output-contract-proof-and-planner-audit-plan.md`
  - `docs/llm-provider-evaluation.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Document the request-parameter root cause, production
  policy decisions, and dual-provider QA criteria.
- **Dependencies**: Sprint 6 staging probes.
- **Acceptance Criteria**:
  - Plan explicitly keeps `provider.require_parameters=true`.
  - Plan explicitly avoids hardcoded `80`/`500` output budgets.
  - Plan explicitly avoids default paid-route `max_price` blockers.
  - Plan includes two-turn real workflow QA for both Cerebras and OpenRouter.
- **Validation**:
  - Documentation review.

### Task 7.2: Serialize OpenRouter-Compatible Token Limit

- **Location**:
  - `lib/chatbot_hub_ve/llm/providers/open_router/request_builder.ex`
  - `test/chatbot_hub_ve/llm/providers/open_router/request_builder_test.exs`
- **Description**: Send `max_tokens` for OpenRouter chat completions instead
  of `max_completion_tokens` on the strict runtime path so
  `provider.require_parameters=true` can admit `openai/gpt-oss-120b` endpoints.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - OpenRouter request bodies include `max_tokens`.
  - OpenRouter request bodies do not include `max_completion_tokens` unless a
    future capability-aware implementation proves the selected route supports
    it.
  - The output limit remains configurable through the existing request/config
    budget flow and is not fixed to diagnostic probe values.
- **Validation**:
  - Request-builder tests.
  - Provider tests confirm outbound payload shape.

### Task 7.3: Make Paid OpenRouter Policy Production-Friendly

- **Location**:
  - `config/config.exs`
  - `config/runtime.exs`
  - `config/deploy.yml`
  - `lib/chatbot_hub_ve/llm/live_open_router.ex`
  - `lib/chatbot_hub_ve/llm/route_catalog.ex`
  - route/widget tests
- **Description**: Keep `data_collection: "deny"`,
  `require_parameters: true`, and `allow_fallbacks: true`, while removing
  default paid-route `max_price` blockers and adding configurable provider
  speed preference.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Paid OpenRouter route policy omits `max_price` by default.
  - `OPENROUTER_MAX_PROMPT_PRICE` and `OPENROUTER_MAX_COMPLETION_PRICE` remain
    optional overrides only when explicitly configured.
  - Staging clear env includes paid `openai/gpt-oss-120b` for OpenRouter QA
    instead of only free routes.
  - Provider policy includes `preferred_min_throughput` for GPT-OSS 120B when
    configured, while still allowing fallbacks.
- **Validation**:
  - RouteCatalog/request-builder/widget tests.
  - Dry-run structured probe verifies strict request proof.

### Task 7.4: Promote OpenRouter GPT-OSS 120B After App-Level Proof

- **Location**:
  - `lib/chatbot_hub_ve/llm/model_catalog.ex`
  - `test/chatbot_hub_ve/llm/model_catalog_test.exs`
  - `docs/llm-provider-evaluation.md`
- **Description**: Mark `openai/gpt-oss-120b` strict-approved only after the
  app-level planner and final-answer probes pass with the real adapter.
- **Dependencies**: Tasks 7.2-7.3.
- **Acceptance Criteria**:
  - Model catalog status reflects actual app-level probe result.
  - Docs record the safe probe result, not raw provider payloads.
- **Validation**:
  - Model catalog tests.
  - Staging structured probes.

### Task 7.5: Dual-Provider Real Workflow QA

- **Location**:
  - staging chat/backend workflow
  - admin attempt audit
  - `docs/llm-provider-evaluation.md`
- **Description**: Run two real turns on each provider using exact backend
  behavior: one simple greeting and one complex product/catalog request in the
  same chat session.
- **Dependencies**: Task 7.4.
- **Acceptance Criteria**:
  - Cerebras session: `Hola` executes planner-only, then complex product
    request executes planner plus final answer.
  - OpenRouter session: `Hola` executes planner-only, then complex product
    request executes planner plus final answer.
  - Total QA scope is four turns across two sessions.
  - No failed or retry attempts.
  - Attempt audit shows strict proof for planner/final-answer calls.
  - Token/latency display remains clear and not duplicated.
- **Validation**:
  - Staging health check.
  - Four-turn QA report with safe attempt IDs, statuses, routes, token counts,
    and failure labels only.

### Sprint 7 Execution Notes

- Implemented the OpenRouter request/policy patch in commit `0bf5a7c`.
- Staging deploy completed and `/up` returned healthy after migrations.
- `mix precommit` passed with `466` tests and `0` failures before the first
  Sprint 7 staging deploy.
- App-level OpenRouter `openai/gpt-oss-120b` structured probes passed after the
  route compatibility fix when using low/excluded reasoning:
  - planner: strict schema proof present, tools omitted,
    `provider.require_parameters=true`, 1,735 input tokens, 175 output tokens,
    2,044 ms.
  - final answer: strict schema proof present, tools omitted,
    `provider.require_parameters=true`, 862 input tokens, 76 output tokens,
    2,240 ms.
- The structured probe now defaults OpenRouter to the same low/excluded
  reasoning setting used by the backend route instead of disabling reasoning
  unless `--no-reasoning` is explicitly passed.
- `openai/gpt-oss-120b` is promoted to `strict_approved` in the model catalog
  only after the app-level planner and final-answer probes passed.
- The first dual-provider workflow QA after `38b8796` showed both providers
  passing the planner-only greeting, but the complex catalog turn still hit the
  app's normal `500` output-token cap. Cerebras truncated the final-answer
  structured response and OpenRouter failed planner JSON at the same cap. The
  follow-up patch raises the configurable LLM/provider/probe output budget to
  `2_000` so normal planned-answer turns are not blocked by the old diagnostic
  ceiling.
- Final staging QA after `eb0b3fe` passed:
  - OpenRouter structured probes passed for planner and final-answer schemas
    with strict output, `tools=false`, `provider.require_parameters=true`, and
    low/excluded reasoning.
  - Cerebras session `chat_sess_yDhrbM0py77HInCSTn-d1KHZ`: greeting completed
    planner-only with attempt `572`; catalog request completed with planner
    attempt `573`, tool evidence count `5`, and final-answer attempt `574`.
  - OpenRouter session `chat_sess_3mDITuayNhRcGWOqYs02sRlB`: greeting completed
    planner-only with attempt `575`; catalog request completed with planner
    attempt `576`, tool evidence count `5`, and final-answer attempt `577`.
  - All four turns completed, all five LLM attempts succeeded, no retries were
    used, and widget settings were restored after the QA script.

## Sprint 8: Prompt Normalization And Non-Regex Answer Handling

**Goal**: Remove semantic regex filtering/mutation from production LLM answers,
normalize prompt layers into one consistent Markdown shape, and reduce memory
duplication with recent transcript context.

**Context**:

- Manual staging QA after Sprint 7 showed a final-answer attempt failing with
  `contract_failure=incomplete_tool_intent_visible` even though strict
  structured output was proven and tool evidence was available.
- That failure was caused by application-side semantic regex over
  `answer_text`, not by invalid JSON or missing schema conformance.
- The product direction is that the model should be controlled by generalized
  prompt/schema rules and evaluated through QA, not by regex filters on top of
  natural-language answers.
- Deterministic redaction remains appropriate for secrets and sensitive
  operational data. The removal applies to semantic answer-quality filtering
  and rewriting, not to security/privacy redaction.

**Demo/Validation**:

- A final-answer response that contains useful text but wording previously
  matching `incomplete_tool_intent_visible` is accepted instead of failed.
- Planner fast-path answers are structurally validated but not rejected because
  of semantic word matches.
- Final-answer text is no longer rewritten to remove product/cart/internal-id
  wording; the schema/prompt/evaluation path owns that behavior.
- `tools_evidence`, `planner_state`, and memory layers use consistent Markdown
  headings and bullet lists rather than mixed semicolon-packed lines.
- Memory suppresses `Temas previos` when recent transcript context is already
  present.

### Task 8.1: Document Non-Regex Answer Handling Policy

- **Location**:
  - `docs/archive/phase-33-structured-output-contract-proof-and-planner-audit-plan.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Record the production policy split between structural
  contract failures and semantic QA/evaluation findings.
- **Dependencies**: Sprint 7 staging QA.
- **Acceptance Criteria**:
  - Structural/schema failures remain hard failures.
  - Natural-language answer-quality issues are not enforced with regex in the
    production response path.
  - Security/privacy redaction remains allowed and explicitly out of scope for
    this removal.
- **Validation**:
  - Documentation review.

### Task 8.2: Remove Semantic Regex Guards From Answer Normalization

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Keep strict response-envelope parsing and selected-product
  validation, but stop failing or mutating `answer_text` based on semantic
  regex matches.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - `invalid_json`, `missing_required_fields`, `blank_answer_text`, invalid
    answer type, and invalid selected product references keep deterministic
    behavior.
  - `incomplete_tool_intent_visible`, `fast_path_catalog_claim`,
    `fast_path_product_claim`, and `fast_path_cart_language` are removed from
    production normalization.
  - Cart/product/internal-id wording is not stripped from the answer text by
    semantic regex.
  - Tests assert the original LLM `answer_text` is preserved.
- **Validation**:
  - Focused recommendation-presentation tests.
  - Focused chat workflow tests if fast-path behavior changes.

### Task 8.3: Normalize Prompt Layers To Consistent Markdown

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/chatbot_hub_ve/chat/memory_test.exs`
- **Description**: Reshape dynamic prompt layers into predictable Markdown
  sections with clear headings, bullet lists, and no fenced JSON.
- **Dependencies**: Task 8.2.
- **Acceptance Criteria**:
  - Tool evidence uses headings such as `## Estado`, `## Consulta`,
    `## Productos`, and `## Uso Permitido`.
  - Planner state uses headings such as `## Decision`, `## Filtro De Precio`,
    `## Plan De Herramientas`, and `## Uso Permitido`.
  - Memory uses headings and bullets consistent with other system layers.
  - No planner/final-answer prompt layer uses fenced JSON.
- **Validation**:
  - PromptBuilder tests for the new shape.
  - Prompt manifest inspection in focused tests.

### Task 8.4: Deduplicate Memory Against Recent Transcript

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/chatbot_hub_ve/chat/memory_test.exs`
- **Description**: Treat memory as durable state, not as a compressed copy of
  the retained transcript.
- **Dependencies**: Task 8.3.
- **Acceptance Criteria**:
  - `Temas previos` is omitted when recent transcript/planner recent transcript
    is included.
  - Other durable memory remains available: active intent, constraints,
    anchored products, negative findings, unresolved questions, and
    clarification count.
  - Prompt manifest token counts reflect the reduced duplicate memory layer.
- **Validation**:
  - Memory prompt tests.
  - PromptBuilder tests for transcript-present and transcript-absent cases.

### Task 8.5: Staging Smoke And Manual-QA Handoff

- **Location**:
  - staging environment
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Deploy Sprint 8 to staging and leave the environment ready
  for manual live-widget QA.
- **Dependencies**: Tasks 8.1-8.4.
- **Acceptance Criteria**:
  - Focused tests and `mix precommit` pass before commit.
  - Staging deploy completes and `/up` is healthy.
  - Manual QA can verify that final answers are no longer regex-failed or
    regex-mutated while structured contracts still protect schema shape.
- **Validation**:
  - Local focused tests.
  - `mix precommit`.
  - Staging health check.

## Testing Strategy

- Unit tests:
  - structured-output metadata builder
  - Cerebras/OpenRouter request builders
  - planner schema and placeholder query normalization
  - LLM error failure-category mapping
- Integration tests:
  - planner-only turn with one real attempt and skipped final-answer step
  - invalid planner JSON with strict request proof in attempt metadata
  - final-answer blank answer with contract-specific category
  - OpenRouter strict routing policy with `require_parameters=true`
- LiveView tests:
  - admin session/turn attempts render strict contract proof
  - planner-only answer workflow row renders skipped token/latency state
- Staging QA:
  - bounded Cerebras probes at or below 5 RPM
  - optional OpenRouter probes only when paid/free route policy is intentional
  - manual live-widget QA as final answer-quality proof

## Potential Risks And Gotchas

- **Provider docs promise strict JSON but runtime still returns invalid JSON**:
  Treat this as route conformance failure only if audit proves strict
  `response_format` was sent and accepted.
- **Capturing request proof leaks sensitive data**: Store hashes, counts,
  booleans, names, and safe settings only. Never persist raw prompts, raw
  customer messages, provider keys, or full provider bodies.
- **Reasoning parameters may interact with structured output**: Probe reasoning
  on/off before changing defaults. If reasoning breaks strict output, prefer
  strict schema correctness for planner/final-answer attempts.
- **Prompt simplification may reduce planner judgment**: Make prompt changes
  after request-proof telemetry exists, and validate with fake-provider tests
  plus staging QA.
- **Tool-query simplification may change retrieval recall**: Preserve
  `normalized_query` quality and test representative follow-up/catalog cases.
- **Admin audit can become noisy**: Keep the table compact and move full safe
  metadata behind details only if needed.
- **Large `chat.ex` refactor temptation**: Keep Phase 33 scoped. Broad
  decomposition waits for Phase 34.

## Rollback Plan

- Revert prompt/schema simplification independently if planner quality drops.
- Disable or demote a provider route if strict-output probes fail with proof.
- Hide new admin diagnostic fields behind existing attempt metadata if the UI
  becomes too noisy; persisted metadata remains safe.
- Restore previous failure category mapping if reports depend on old labels,
  while documenting the temporary compatibility layer.
- If Phase 33 reveals the strict-output issue is provider-side and unresolved,
  keep the current failed/retry widget behavior and move route replacement or
  provider fallback policy into a follow-up plan.
