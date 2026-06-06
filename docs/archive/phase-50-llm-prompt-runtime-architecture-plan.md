# Plan: Phase 50 LLM Prompt Runtime Architecture

**Generated**: 2026-06-05
**Estimated Complexity**: Critical / Security-Sensitive
**Status**: Complete (2026-06-06)

## Overview

Phase 50 turns the current LLM workflow review into a concrete implementation
contract. The goal is to make prompt ownership, prompt format, retry execution,
manifest storage, token cost, and widget retry QA easier to reason about without
expanding the public widget contract or the read-only e-commerce contract.

This phase should preserve the current `planned_tool_answer` workflow while
making its layers explicit:

- Stable deterministic contracts for planner, tool orchestration, final answer,
  read-only e-commerce policy, and schema/version metadata.
- Session/context deterministic layers for tenant expertise, assistant voice,
  workflow state, RAG/live facts, tool evidence, and AgentMemory context.
- Non-deterministic model outputs constrained by strict JSON schemas and
  post-response validators.
- Safe manifests that store hashes, layer IDs, versions, counts, source
  references, and selected/omitted reasons instead of raw prompt content.
- A single shared LLM attempt runtime path for strict planner/final/memory
  phases, with tool-call attempts remaining a separate execution mode.

Phase 50 may include the widget retry-message QA/fix only if the change remains
small and behavior-preserving: tests plus a limited TypeScript state correction
so stale retry CTAs disappear after a recovered workflow succeeds. If the QA
finds a broader public contract or UX change, defer that work to Phase 51.

Because this phase touches prompt storage, LLM retries, tenant-scoped audit data,
browser widget behavior, and staging QA, execute one Sprint per batch. Complete
validation and create one commit per Sprint before continuing.

## Architecture References

Local references:

- `AGENTS.md`
- `docs/architecture.md`
- `docs/security.md`
- `docs/llm-provider-evaluation.md`
- `docs/deployment/staging-runbook.md`
- `docs/planner-execution-discipline.md`
- `docs/archive/phase-48-honcho-agent-memory-architecture-plan.md`
- `docs/archive/phase-49-unified-llm-attempt-runtime-plan.md`
- `/home/loldlm/python_projects/honcho/src/llm/runtime.py`
- `/home/loldlm/python_projects/honcho/src/llm/api.py`
- `/home/loldlm/python_projects/honcho/src/llm/tool_loop.py`
- `/home/loldlm/python_projects/honcho/src/deriver/prompts.py`
- `/home/loldlm/python_projects/hermes-agent/agent/system_prompt.py`
- `/home/loldlm/python_projects/hermes-agent/agent/context_engine.py`
- `/home/loldlm/python_projects/hermes-agent/agent/context_compressor.py`
- `/home/loldlm/python_projects/hermes-agent/agent/memory_manager.py`
- `/home/loldlm/python_projects/hermes-agent/agent/prompt_caching.py`
- `/home/loldlm/python_projects/hermes-agent/agent/tool_guardrails.py`

External docs consulted while drafting:

- Playwright official docs via Context7: environment-driven `baseURL`,
  browser selection, dot reporter, and failure-only screenshots/traces.

## Prerequisites

- Read `docs/planner-execution-discipline.md` before executing this plan.
- Treat this as critical/security-sensitive: one Sprint per execution batch.
- Keep e-commerce read-only: no cart, checkout, order mutation, product mutation,
  or support handoff behavior.
- Keep browser widget public contracts stable: `/widget/v1/embed.js`,
  `/widget/v1/frame`, iframe bundle names, script data attributes,
  `window.ChatbotHubVeWidget`, postMessage events, storage keys, SSE event
  names, API payloads, public error codes, DOM hooks, and CSS hooks.
- Do not add Honcho, Hermes, or any external memory/runtime dependency.
- Do not add a new frontend runtime or broad widget rewrite.
- Do not persist raw prompts, raw messages, raw provider bodies, hidden
  reasoning, credentials, tokens, authorization headers, raw e-commerce
  credentials, or full transcripts.
- Local QA comes first. Staging QA uses environment variables and the current
  staging URL `http://82.39.186.26:34159`.

## Sprint 1: Prompt Layer Contract And Baseline Inventory

**Goal**: Define the Phase 50 prompt ownership model and create behavior-neutral
inventory tests before refactoring runtime code.

**Demo/Validation**:

- The docs describe stable/context/volatile prompt tiers and ES/EN language
  policy.
- Tests prove current prompt layers can be inventoried without changing prompt
  output.
- No provider calls are made.

### Task 1.1: Document Phase 50 Prompt Ownership

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: Add a Phase 50 section that defines prompt tiers, ownership,
  safe manifest requirements, and language policy.
- **Dependencies**: None
- **Acceptance Criteria**:
  - Docs distinguish deterministic prompt layers from non-deterministic model
    outputs.
  - Docs define `stable`, `context`, and `volatile` tiers.
  - Docs state that internal prompts may use English for schema/debug precision
    where useful, while shopper-facing final answer text remains Spanish unless
    future tenant settings explicitly allow another visible language.
  - Docs state that manifests must not store raw prompt content.
- **Validation**:
  - Proofread docs.

### Task 1.2: Add Prompt Layer Inventory Fixture

- **Location**:
  - `test/support/fixtures/prompt_layers/phase_50_layers.json`
  - `test/chatbot_hub_ve/chat/prompt_layer_inventory_test.exs`
- **Description**: Add a test fixture that enumerates current prompt layers,
  expected owners, phases, roles, formats, and whether each layer is stable,
  context, volatile, or model output.
- **Dependencies**: Task 1.1
- **Acceptance Criteria**:
  - Fixture covers planner, planner-after-tools, tool orchestrator, final answer,
    tenant expertise, assistant voice, RAG/evidence, workflow state, planner
    state, AgentMemory, recall, and recent transcript layers.
  - Tests fail if a current layer is unclassified.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_layer_inventory_test.exs`

### Task 1.3: Add Behavior-Neutral Prompt Snapshot Tests

- **Location**:
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/support/fixtures/prompt_layers/`
- **Description**: Add compact snapshot/hash assertions for representative
  planner, after-tools, tool-orchestrator, and final-answer prompt builds.
- **Dependencies**: Task 1.2
- **Acceptance Criteria**:
  - Tests record layer order, roles, token estimates, and input hashes.
  - Tests do not store sensitive customer text or raw provider payloads.
  - Tests give a stable baseline before prompt wording/refactor work.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

## Sprint 2: PromptSpec Registry And Renderer

**Goal**: Introduce a first-class prompt layer registry without changing runtime
behavior.

**Demo/Validation**:

- Existing prompts still build.
- New `PromptSpec` metadata can describe current layers.
- The renderer supports XML, text, and JSON-schema references without changing
  provider requests yet.

### Task 2.1: Add PromptSpec Data Model

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_spec.ex`
  - `test/chatbot_hub_ve/chat/prompt_spec_test.exs`
- **Description**: Add structs for prompt layers with `id`, `version`, `owner`,
  `phase`, `tier`, `role`, `format`, `determinism`, `priority`, `token_cap`,
  `schema_ref`, and `persistence_policy`.
- **Dependencies**: Sprint 1
- **Acceptance Criteria**:
  - Supported formats include `:xml`, `:json_schema`, `:text`, and `:markdown`.
  - Supported persistence policies include `:hash_only`, `:safe_metadata`, and
    `:never`.
  - Invalid combinations, such as model-output layers stored as raw prompt
    manifests, are rejected.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_spec_test.exs`

### Task 2.2: Add Prompt Layer Registry

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_layer_registry.ex`
  - `test/chatbot_hub_ve/chat/prompt_layer_registry_test.exs`
- **Description**: Map existing prompt layers to `PromptSpec` entries.
- **Dependencies**: Task 2.1
- **Acceptance Criteria**:
  - Registry covers all layers in the Sprint 1 inventory fixture.
  - Registry can answer which layers are allowed for each phase.
  - Registry marks stable layers as candidates for future provider prompt cache
    hints.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_layer_registry_test.exs`

### Task 2.3: Add Renderer/Packer Boundary

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_pack.ex`
  - `test/chatbot_hub_ve/chat/prompt_pack_test.exs`
- **Description**: Add a behavior-neutral packer that converts `PromptSpec`
  layers into current `LLM.Message` structs after ordering and budget metadata
  calculation.
- **Dependencies**: Task 2.2
- **Acceptance Criteria**:
  - Packer preserves current role/content output when fed current layers.
  - Packer computes layer hashes and token estimates.
  - Packer does not persist content.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_pack_test.exs`

## Sprint 3: Safe Prompt Manifest Storage

**Goal**: Remove raw prompt content from persisted prompt manifests and admin
surfaces.

**Demo/Validation**:

- New manifests contain layer IDs, hashes, token estimates, source refs, and
  selected/omitted metadata.
- Admin/debug surfaces still show useful safe summaries.
- Tests prove raw prompt content is not persisted.

### Task 3.1: Refactor PromptManifest To Hash-Only Layers

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_manifest.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/chatbot_hub_ve/chat/prompt_manifest_test.exs`
- **Description**: Replace stored layer message `content` with content hashes,
  token estimates, role, layer ID, tier, format, sequence, and safe source refs.
- **Dependencies**: Sprint 2
- **Acceptance Criteria**:
  - `PromptManifest.build/2` no longer includes raw message content.
  - Source token totals remain available.
  - Existing prompt builder tests are updated to assert safe manifest fields.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_manifest_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

### Task 3.2: Update Context Manifest Persistence

- **Location**:
  - `lib/chatbot_hub_ve/chat/context_manifests.ex`
  - `lib/chatbot_hub_ve/chat/attempt_context_manifest.ex`
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
  - `test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`
- **Description**: Ensure persisted `llm_attempt_context_manifests` rows store
  only safe manifests.
- **Dependencies**: Task 3.1
- **Acceptance Criteria**:
  - Manifest creation rejects or scrubs prompt content, raw transcripts, provider
    bodies, credentials, tokens, and hidden reasoning.
  - Admin audit LiveViews render safe layer summaries, not raw prompt text.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
  - `mix test test/chatbot_hub_ve_web/live/admin/chat_audit_live_test.exs`

### Task 3.3: Remove Development-Only Deprecated Manifest Data

- **Location**:
  - `priv/repo/migrations/*`
  - `lib/chatbot_hub_ve/admin_operations*.ex`
  - `test/chatbot_hub_ve/admin_operations_test.exs`
- **Description**: Because the app is still in development, add the narrowest
  migration or reset-safe cleanup needed to drop deprecated raw manifest fields
  or normalize existing development rows.
- **Dependencies**: Task 3.2
- **Acceptance Criteria**:
  - Development data no longer depends on raw prompt content fields.
  - Migration is reviewed for rollback behavior and indexes.
  - No production preservation path is required unless a later deployment
    decision changes that.
- **Validation**:
  - `mix ecto.migrate`
  - `mix test test/chatbot_hub_ve/admin_operations_test.exs`

## Sprint 4: PromptBuilder Decomposition With Current Behavior Preserved

**Goal**: Move current prompt assembly through `PromptSpec` boundaries without
changing model behavior yet.

**Demo/Validation**:

- Planner, tool, after-tools, and final prompt tests pass.
- Layer hashes/order remain equivalent to Sprint 1 baselines except for
  manifest safety fields.

### Task 4.1: Extract Stable Contract Builders

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompts/contracts.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Move global final-answer, planner, and tool-orchestrator
  contracts out of the monolithic `PromptBuilder`.
- **Dependencies**: Sprint 3
- **Acceptance Criteria**:
  - Existing contract text is unchanged in this task.
  - Contract specs include version IDs and language metadata.
  - `PromptBuilder` delegates contract rendering.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

### Task 4.2: Extract Evidence And Workflow Layer Builders

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompts/evidence_layers.ex`
  - `lib/chatbot_hub_ve/chat/prompts/workflow_layers.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Move RAG/evidence, workflow state, planner state, tool state,
  and planner review layer construction into focused modules.
- **Dependencies**: Task 4.1
- **Acceptance Criteria**:
  - Layer content remains behavior-equivalent.
  - XML rendering still uses `PromptXml`.
  - Layer specs record owner and persistence policy.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/chat/evidence_contract_test.exs`

### Task 4.3: Route PromptBuilder Through PromptPack

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/prompt_pack.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
- **Description**: Build prompt messages from specs and layer content through
  the new packer.
- **Dependencies**: Task 4.2
- **Acceptance Criteria**:
  - Planner, tool, after-tools, terminal-decision, and final prompts still pass
    existing behavioral tests.
  - Prompt manifests are rebuilt through safe layer metadata.
  - No provider behavior changes are intentionally introduced.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

## Sprint 5: Prompt Wording And Language Policy

**Goal**: Improve prompt wording and decide English/Spanish placement after the
layer ownership model is explicit.

**Demo/Validation**:

- Prompt text is shorter, clearer, and phase-specific.
- Visible shopper answers remain Spanish.
- Strict JSON schemas remain precise.

### Task 5.1: Define ES/EN Prompt Language Rules

- **Location**:
  - `docs/architecture.md`
  - `lib/chatbot_hub_ve/chat/prompts/contracts.ex`
  - `test/chatbot_hub_ve/chat/prompt_layer_registry_test.exs`
- **Description**: Establish practical rules for language usage:
  shopper-visible answer constraints in Spanish, tenant e-commerce voice in
  Spanish, internal schema names and machine-facing descriptions in English when
  precision improves validation, and XML tags stable in one naming convention.
- **Dependencies**: Sprint 4
- **Acceptance Criteria**:
  - Each prompt spec has language metadata.
  - No shopper-facing contract permits visible XML, JSON, tool names, schema
    terms, hidden reasoning, SKU/internal IDs, or provider jargon.
  - Tests assert final visible answer language policy remains Spanish.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_layer_registry_test.exs`

### Task 5.2: Shorten Stable Contracts

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompts/contracts.ex`
  - `test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Trim repeated global safety wording across planner, tool, and
  final contracts while preserving read-only and grounding guarantees.
- **Dependencies**: Task 5.1
- **Acceptance Criteria**:
  - Stable contract token estimates decrease or remain flat.
  - No contract loses tenant scoping, grounding, no-mutation, no-invention, or
    no-secret rules.
  - Evaluation fixtures still pass or record intentional quality changes.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`
  - `mix test test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`

### Task 5.3: Normalize Tenant Expertise And Voice Layers

- **Location**:
  - `lib/chatbot_hub_ve/chat/tenant_expertise.ex`
  - `lib/chatbot_hub_ve/chat/assistant_voice.ex`
  - `test/chatbot_hub_ve/chat/tenant_expertise_test.exs`
  - `test/chatbot_hub_ve/chat/assistant_voice_test.exs`
- **Description**: Keep tenant expertise as store-specific guidance, not generic
  policy repetition. Keep voice compact and final-answer only where possible.
- **Dependencies**: Task 5.2
- **Acceptance Criteria**:
  - Tenant expertise warnings continue rejecting product facts, credentials,
    provider behavior, and repeated global rules.
  - Planner voice remains concise and internal.
  - Final answer voice remains visible-language-focused.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/tenant_expertise_test.exs`
  - `mix test test/chatbot_hub_ve/chat/assistant_voice_test.exs`

## Sprint 6: Token Budget And Prompt Cache Readiness

**Goal**: Make token budgets enforceable across all layers, including system
layers, and prepare stable-prefix cache metadata without changing providers.

**Demo/Validation**:

- Required layers cannot silently exceed the hard cap.
- Selected/omitted layer reasons are visible in safe manifests.
- Stable prompt tier hashes can be used later for provider cache hints.

### Task 6.1: Replace System-Only Hard-Cap Preservation

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_pack.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`
- **Description**: Replace `system`-role preservation as the only hard-cap rule
  with layer-level required/optional selection and explicit overflow handling.
- **Dependencies**: Sprint 5
- **Acceptance Criteria**:
  - Required stable contracts are counted against the hard cap.
  - Optional volatile layers are omitted before stable contracts are truncated.
  - Oversized required layers fail clearly in tests rather than silently
    exceeding budget.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_window_policy_test.exs`
  - `mix test test/chatbot_hub_ve/chat/prompt_builder_test.exs`

### Task 6.2: Add Prompt Tier Hashes

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_manifest.ex`
  - `lib/chatbot_hub_ve/chat/prompt_pack.ex`
  - `test/chatbot_hub_ve/chat/prompt_manifest_test.exs`
- **Description**: Record `stable_hash`, `context_hash`, and `volatile_hash`
  in safe manifests.
- **Dependencies**: Task 6.1
- **Acceptance Criteria**:
  - Hashes are deterministic for identical layer content.
  - Hashes do not expose content.
  - Future provider cache controls can use the stable hash.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/prompt_manifest_test.exs`

### Task 6.3: Add Token Economy Diagnostics

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/scoring.ex`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Add safe report fields showing token distribution by tier and
  phase.
- **Dependencies**: Task 6.2
- **Acceptance Criteria**:
  - Reports show per-phase stable/context/volatile token estimates.
  - Reports do not show prompt text.
  - Reports can compare before/after prompt wording changes.
- **Validation**:
  - `mix test test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`

## Sprint 7: Chat AttemptRuntime Unification

**Goal**: Make chat strict planner/final phases use `LLM.AttemptRuntime` as the
single retry/fallback decision owner.

**Demo/Validation**:

- Planner and final strict schema retry/fallback tests pass through the shared
  runtime.
- Tool-call attempts remain outside strict `response_format`.
- Chat attempt audit rows remain tenant-scoped and safe.

### Task 7.1: Add Chat Attempt Persistence Adapter

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/chat_attempt_runtime_adapter.ex`
  - `test/chatbot_hub_ve/chat/runtime/chat_attempt_runtime_adapter_test.exs`
- **Description**: Add an adapter similar to `AgentMemory.ReasoningAttemptRunner`
  that persists one chat attempt row per `AttemptRuntime` result.
- **Dependencies**: Sprint 6
- **Acceptance Criteria**:
  - Adapter stores safe metadata only.
  - Adapter creates context manifests through the safe manifest path.
  - Adapter preserves `attempt_number`, phase metadata, route IDs, retry policy,
    and structured-output metadata.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/chat_attempt_runtime_adapter_test.exs`

### Task 7.2: Migrate PlannerPhase Strict Calls

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/chat_attempt_adapter.ex`
  - `test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
  - `test/chatbot_hub_ve/chat/runtime/chat_attempt_adapter_test.exs`
- **Description**: Route planner strict JSON provider calls through
  `LLM.AttemptRuntime.complete_with_retries/3`.
- **Dependencies**: Task 7.1
- **Acceptance Criteria**:
  - Planner contract failures retry/fallback through `AttemptRetryPolicy`.
  - Planner successful/failed attempts retain existing audit behavior.
  - Planner fast-path behavior is unchanged.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/chat_attempt_adapter_test.exs`

### Task 7.3: Migrate FinalAnswerPhase Strict Calls

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Route final-answer strict JSON provider calls through the
  shared runtime.
- **Dependencies**: Task 7.2
- **Acceptance Criteria**:
  - Unexpected final tool calls remain a retryable strict contract failure when
    policy allows.
  - Selected product validation still happens before message persistence.
  - Successful final answer creates one final assistant message.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`

### Task 7.4: Deprecate Duplicated AttemptRunner Retry Logic

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
- **Description**: Remove or narrow duplicated structured contract retry logic
  from `AttemptRunner` after strict chat phases use the shared runtime. Keep
  only behavior required for streaming/tool-call attempts that are not strict
  response-format phases.
- **Dependencies**: Task 7.3
- **Acceptance Criteria**:
  - No duplicate retry/fallback taxonomy remains for strict planner/final calls.
  - Tool-call attempts still execute correctly.
  - All safe metadata fields are preserved.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/runtime/attempt_runner_test.exs`
  - `mix test test/chatbot_hub_ve/llm/attempt_runtime_retry_test.exs`

## Sprint 8: AgentMemory Query-Aware Context Selection

**Goal**: Improve memory relevance and stale-context handling while preserving
the safe AgentMemory data model.

**Demo/Validation**:

- Memory context assembly selects relevant items by phase, query, freshness, and
  contradiction handling.
- Manifests explain selected and omitted memory layers without raw content.

### Task 8.1: Add Memory Query Plan

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/query_plan.ex`
  - `test/chatbot_hub_ve/agent_memory/query_plan_test.exs`
- **Description**: Add a deterministic query plan derived from latest user
  message, planner annotations, workflow phase, current session, and tenant
  scope.
- **Dependencies**: Sprint 7
- **Acceptance Criteria**:
  - Query plan records intent, follow-up references, recency windows, memory
    product types, and contradiction preference.
  - Query plan stores only safe hashes and classifications.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/query_plan_test.exs`

### Task 8.2: Apply Query Plan In ContextAssembler

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/context_assembler.ex`
  - `lib/chatbot_hub_ve/agent_memory/context_budget.ex`
  - `test/chatbot_hub_ve/agent_memory/context_assembler_test.exs`
- **Description**: Use query-plan relevance, freshness, and contradiction rules
  before token-priority packing.
- **Dependencies**: Task 8.1
- **Acceptance Criteria**:
  - Planner gets compact current intent and follow-up memory.
  - Final answer gets only memory that helps visible answer continuity.
  - Tool orchestrator gets minimal memory context.
  - Omitted memory items include safe omission reasons.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/context_assembler_test.exs`

### Task 8.3: Add Reference-Only Summary Wording

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/summarizer.ex`
  - `lib/chatbot_hub_ve/agent_memory/context_assembler.ex`
  - `test/chatbot_hub_ve/agent_memory/summarizer_test.exs`
  - `test/chatbot_hub_ve/agent_memory/context_assembler_test.exs`
- **Description**: Apply Hermes-style summary framing: summaries are background
  reference, latest user message wins, stale active tasks must not override the
  current turn.
- **Dependencies**: Task 8.2
- **Acceptance Criteria**:
  - Summary/current-state layers do not read like fresh user instructions.
  - Tests cover topic change, stop/reverse signal, and stale follow-up cases.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/summarizer_test.exs`
  - `mix test test/chatbot_hub_ve/agent_memory/context_assembler_test.exs`

## Sprint 9: Final Answer Grounding Guard

**Goal**: Prevent unsupported price, stock, availability, policy, and delivery
claims in `answer_text`.

**Demo/Validation**:

- Selected product validation still works.
- Free-text claims are checked against evidence or degraded safely.
- Retryable grounding failures can use shared runtime retry policy.

### Task 9.1: Add Claim Signal Extractor

- **Location**:
  - `lib/chatbot_hub_ve/chat/answer_claims.ex`
  - `test/chatbot_hub_ve/chat/answer_claims_test.exs`
- **Description**: Add deterministic extraction for high-risk claim signals:
  prices, currencies, stock, availability, purchasability, delivery, returns,
  warranty, payment methods, and store policies.
- **Dependencies**: Sprint 8
- **Acceptance Criteria**:
  - Extractor is conservative and language-aware for Spanish shopper answers.
  - Extractor avoids storing raw customer text in metadata.
  - Extractor returns safe claim categories and normalized values where possible.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/answer_claims_test.exs`

### Task 9.2: Validate Claims Against Evidence

- **Location**:
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Replace the pass-through `grounded_answer/4` with a
  deterministic verifier for high-risk claims.
- **Dependencies**: Task 9.1
- **Acceptance Criteria**:
  - Unsupported claims produce a structured contract failure.
  - Valid selected product card facts remain allowed.
  - If evidence is absent, final answer can explain the limitation without
    inventing facts.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`

### Task 9.3: Add Grounding Failure Retry Metadata

- **Location**:
  - `lib/chatbot_hub_ve/llm/contract_failure.ex`
  - `lib/chatbot_hub_ve/llm/attempt_retry_policy.ex`
  - `test/chatbot_hub_ve/llm/contract_failure_test.exs`
  - `test/chatbot_hub_ve/llm/attempt_retry_policy_test.exs`
- **Description**: Classify supported claim-grounding failures as retryable when
  the model can repair the answer against the same evidence.
- **Dependencies**: Task 9.2
- **Acceptance Criteria**:
  - Grounding failure metadata is safe and does not include raw answer text.
  - Retry budget remains bounded.
  - Non-repairable policy failures do not route-fallback indefinitely.
- **Validation**:
  - `mix test test/chatbot_hub_ve/llm/contract_failure_test.exs`
  - `mix test test/chatbot_hub_ve/llm/attempt_retry_policy_test.exs`

### Task 9.4: Guard Planner Fast-Path Visible Answers

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - `lib/chatbot_hub_ve/chat/recommendation_presentation.ex`
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/chat/prompts/contracts.ex`
  - `test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
  - `test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
- **Description**: Apply the Sprint 9 high-risk claim guard to planner-only
  visible answers before a planner attempt is accepted. `answer_now` and
  `needs_clarification` remain LLM-generated, but they must not bypass the
  final-answer grounding policy with unsupported price, stock, availability,
  delivery, warranty, payment, return, or store-policy claims.
- **Dependencies**: Task 9.3
- **Acceptance Criteria**:
  - Planner fast-path validation rejects unsupported high-risk positive or
    negative claims without storing raw answer text in metadata.
  - Limitation or clarification phrasing remains allowed.
  - Rejected planner fast-path answers consume the existing bounded same-route
    response retry budget, allowing the planner to repair by removing the claim
    or choosing the evidence/final-answer path.
  - Planner prompt/schema wording makes the fast-path ownership boundary clear.
- **Validation**:
  - `mix test test/chatbot_hub_ve/chat/recommendation_presentation_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`

## Sprint 10: Widget Retry State QA And Small Fix

**Goal**: Add token-efficient browser QA for the stale retry CTA issue and apply
only a small TypeScript state fix if needed.

**Demo/Validation**:

- Local widget QA proves a transient failed/recovered turn does not leave a
  stale `Reintentar` button after the workflow finishes successfully.
- Staging QA can run against `http://82.39.186.26:34159` through env vars.
- Reports stay compact: pass/fail counts, failed test name, first useful error,
  and artifact paths.

### Task 10.1: Add Widget Retry State Unit Coverage

- **Location**:
  - `assets/js/widget_frame.ts`
  - `assets/js/widget_frame/types.ts`
  - `assets/js/widget_frame/errors.ts`
  - `assets/package.json`
  - `assets/tsconfig.json`
- **Description**: If current structure allows it, extract a minimal pure helper
  around turn/message retry state transitions and add TypeScript-level tests or
  compile-time coverage. If the file shape makes unit tests too invasive, record
  that and rely on browser QA in Task 10.2.
- **Dependencies**: Sprint 9
- **Acceptance Criteria**:
  - Existing widget public contracts remain unchanged.
  - `npm --prefix assets run typecheck` passes.
  - No browser logs expose widget tokens, session IDs, raw messages, provider
    errors, or authorization headers.
- **Validation**:
  - `npm --prefix assets run typecheck`

### Task 10.2: Add Generic Playwright Harness Scenario

- **Location**:
  - `.qa/web/`
  - `.qa/web/tests/widget-retry-state.spec.ts`
  - `.qa/web/playwright.config.ts`
  - `.qa/web/package.json`
- **Description**: Add a compact Playwright scenario for the widget retry state.
  Configure `baseURL` from `BASE_URL`, default local URL to
  `http://localhost:4000`, run Chromium only by default, use dot/JSON reporter,
  and capture screenshots/traces only on failure.
- **Dependencies**: Task 10.1
- **Acceptance Criteria**:
  - Test can run locally without production credentials.
  - Staging run uses env vars for tenant ID, widget token, origin/page path, and
    optional test prompt.
  - Test asserts that any retry CTA created for a failed turn is removed or
    hidden after a successful completed turn snapshot/SSE recovery.
  - Test avoids full DOM dumps and stores artifacts only on failure.
- **Validation**:
  - `cd .qa/web && npm install`
  - `cd .qa/web && npx playwright install chromium`
  - `cd .qa/web && BASE_URL=http://localhost:4000 npx playwright test --project=chromium --reporter=dot`

### Task 10.3: Apply Small Retry State Correction If QA Reproduces Bug

- **Location**:
  - `assets/js/widget_frame.ts`
  - `assets/js/widget_frame/types.ts`
- **Description**: Apply the smallest correction needed so successful SSE
  `completed` events and successful session snapshot hydration clear stale
  retryable state for the associated assistant turn/message.
- **Dependencies**: Task 10.2
- **Acceptance Criteria**:
  - On `completed`, assistant message has `retryable=false` and
    `retryAvailableAt=null`.
  - Snapshot refresh reconciles a previously failed turn that later completes,
    replacing fallback retry text with the completed assistant response.
  - The manual retry button still appears for genuinely failed retryable turns.
  - Public SSE/API contracts do not change.
- **Validation**:
  - `npm --prefix assets run typecheck`
  - `mix test test/chatbot_hub_ve_web/controllers/widget/frame_controller_test.exs`
  - `.qa/web` retry-state Playwright test, local first.

### Task 10.4: Staging Dry Run

- **Location**:
  - `.qa/web/`
  - `docs/deployment/staging-runbook.md`
- **Description**: Add a staging command and runbook note for the widget retry
  smoke using env vars.
- **Dependencies**: Task 10.3
- **Acceptance Criteria**:
  - Command supports:
    - `BASE_URL=http://82.39.186.26:34159`
    - `WIDGET_TENANT_PUBLIC_ID`
    - `WIDGET_TOKEN`
    - `WIDGET_ORIGIN`
    - optional `WIDGET_TEST_PROMPT`
  - Staging report includes no secrets and no raw provider payloads.
  - Live LLM usage is opt-in and capped.
- **Validation**:
  - Staging command runs only when env vars are present.
  - Report compact result in handoff.

## Sprint 11: End-To-End Evaluation And Cleanup

**Goal**: Prove Phase 50 improves ownership, storage safety, token economy,
retry reliability, and widget QA without leaving obsolete code paths.

**Demo/Validation**:

- Focused tests pass.
- `mix precommit` passes.
- Safe evaluation reports show prompt tier/token changes and retry behavior.
- Deprecated strict retry code and unsafe manifest paths are removed.

### Task 11.1: Update Assistant Evaluation Reporting

- **Location**:
  - `lib/chatbot_hub_ve/operations/assistant_evaluation*.ex`
  - `test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`
- **Description**: Update reports to include Phase 50 prompt tier diagnostics,
  safe manifest proof, strict/tool execution mode counts, and widget QA status
  if available.
- **Dependencies**: Sprint 10
- **Acceptance Criteria**:
  - Reports expose token/cost improvements without raw prompt text.
  - Reports show whether strict chat phases used `LLM.AttemptRuntime`.
  - Reports distinguish tool-call attempts from strict response-format attempts.
- **Validation**:
  - `mix test test/chatbot_hub_ve/operations/assistant_evaluation_test.exs`

### Task 11.2: Remove Deprecated Code And Tests

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/attempt_runner.ex`
  - `lib/chatbot_hub_ve/chat/runtime/chat_attempt_adapter.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - related tests
- **Description**: Remove unused/deprecated strict retry, prompt stuffing, and
  manifest-content code paths that Phase 50 replaces.
- **Dependencies**: Task 11.1
- **Acceptance Criteria**:
  - No dead strict-retry path remains for planner/final.
  - No code path persists raw prompt manifest content.
  - Module size and compile warnings remain within project gates.
- **Validation**:
  - `mix xref graph --format stats --label compile-connected`
  - `mix test test/chatbot_hub_ve/chat test/chatbot_hub_ve/llm`

### Task 11.3: Full Phase 50 Validation

- **Location**: repository-wide
- **Description**: Run final validation and capture safe handoff evidence.
- **Dependencies**: Task 11.2
- **Acceptance Criteria**:
  - `mix precommit` passes.
  - `npm --prefix assets run typecheck` passes.
  - Local Playwright smoke passes if Sprint 10 added browser QA.
  - Staging Playwright smoke runs only with env vars and reports compact output.
  - Final diff contains no raw secrets, raw prompts, raw provider payloads, or
    unredacted transcripts.
- **Validation**:
  - `mix precommit`
  - `npm --prefix assets run typecheck`
  - `.qa/web` compact Playwright command when configured

## Testing Strategy

- Run focused tests per Sprint before `mix precommit`.
- For prompt changes, compare layer inventory, tier token estimates, safe
  manifest fields, and evaluation quality labels.
- For strict runtime unification, run:
  - `mix test test/chatbot_hub_ve/llm/attempt_runtime*.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/planner_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/final_answer_phase_test.exs`
  - `mix test test/chatbot_hub_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
- For AgentMemory relevance, run:
  - `mix test test/chatbot_hub_ve/agent_memory/context_assembler_test.exs`
  - `mix test test/chatbot_hub_ve/agent_memory/eval_suite_test.exs`
- For widget work, use token-efficient QA:
  - project-native typecheck first,
  - then compact Playwright Chromium smoke,
  - failure-only artifacts,
  - no full DOM dumps or trace logs in handoff.
- Final validation should include `mix precommit`.

## Potential Risks & Gotchas

- Prompt refactors can silently alter model behavior. Mitigation: Sprint 1
  inventory/snapshot tests before wording changes.
- Improving prompt wording and refactoring prompt ownership in the same phase
  can blur cause/effect. Mitigation: decompose first, then wording in Sprint 5.
- Removing raw prompt content from manifests may break admin/debug expectations.
  Mitigation: replace raw content with layer hashes, source refs, token counts,
  and selected/omitted reasons before removing content.
- Chat runtime unification can accidentally mix strict response-format attempts
  and tool-call attempts. Mitigation: keep execution mode explicit and test that
  tool attempts do not send strict `response_format`.
- Claim grounding can be too aggressive and reject natural Spanish answers.
  Mitigation: start with high-risk claim categories only and make the extractor
  conservative.
- Widget retry QA may reveal a larger stale-turn reconciliation issue. Mitigation:
  Phase 50 allows only small TypeScript state corrections; broader public widget
  behavior moves to Phase 51.
- Staging QA can consume live LLM quota. Mitigation: env-gated, opt-in, compact,
  single-scenario runs only.
- `.qa/web` may already contain generated files. Mitigation: inspect existing
  harness before editing and preserve useful existing QA setup.

## Rollback Plan

- PromptSpec and prompt wording changes can be rolled back Sprint-by-Sprint by
  restoring `PromptBuilder` delegation to the previous builder path.
- Safe manifest changes can be rolled back by restoring prior manifest schema in
  development data only; do not reintroduce raw prompt persistence after security
  tests pass unless explicitly approved.
- Runtime unification can be rolled back by switching planner/final ops back to
  `AttemptRunner.complete_phase/1` while keeping safe manifest changes.
- AgentMemory query-plan changes can be disabled by falling back to the existing
  priority/token selection path.
- Widget retry QA can be kept even if the TypeScript correction is rolled back.
- Staging QA changes can be disabled by omitting staging env vars.

## Phase 51 Deferral Criteria

Move work to Phase 51 if any of these are discovered:

- The retry CTA bug requires public SSE/API contract changes.
- The widget needs a broader state-machine rewrite or new frontend test
  framework.
- Provider prompt caching requires provider-specific API changes beyond safe
  metadata/hash preparation.
- Final answer grounding requires an LLM-based verifier rather than deterministic
  high-risk claim checks.
- Prompt wording changes cause quality regressions that need a separate model
  tuning/evaluation phase.
