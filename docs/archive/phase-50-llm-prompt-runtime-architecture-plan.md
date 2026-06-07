# Plan: Phase 50 LLM Prompt Runtime Architecture

**Generated**: 2026-06-05
**Estimated Complexity**: Critical / Security-Sensitive
**Status**: Complete and archived (2026-06-07)

**Final audited application release**:
`29a4623664042bdd72243f51d98f1a41f1bc4f74`

**Rollback release**:
`31566e3126a1791852f36216ee6e8e4c51e6e501`

**Closure evidence**:

- `mix precommit`: 847 tests, 0 failures.
- Credo, Dialyzer, TypeScript, security, dependency, and compile-cycle gates
  passed.
- Local retry-state Playwright: 5 passed.
- Staging responsive QA: 10 passed, 10 expected project-specific skips.
- Final real Rails widget QA: 1 passed in 30.8 seconds, with catalog cards,
  zero observed retry CTA state, zero browser errors, and zero failed requests.
- Safe backend correlation: 1 completed turn, 6 successful attempts, 0 retries,
  and empty attempt/runtime failure summaries.
- Final audit and residual risks:
  `docs/phase-50-sprint-13-quality-audit.md`.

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

## Sprint 12: Real Rails Storefront Deployment And Widget QA

**Goal**: Deploy the Phase 50 candidate to staging and prove the real Rails
storefront widget completes one live LLM workflow without displaying a transient
or stale retry CTA. Fix bounded backend or widget defects found by this QA,
redeploy, and stop for a new Sprint plan if remediation would require a broad
contract or architecture change.

**Staging Targets**:

- Rails storefront: `http://82.39.186.26:34159`
- Chatbot Hub: `http://82.39.186.26:34160`
- Active tenant: `ten_g6PuNsp2Cjaz4cpT`
- Browser: headless Chromium through `.qa/web`

**Demo/Validation**:

- The deployed Hub release SHA matches the Sprint 12 candidate.
- Rails renders the real Hub embed and the widget shell opens successfully.
- One synthetic product-discovery message completes through the real widget,
  Hub API/SSE path, tenant route order, and live LLM workflow.
- No retry CTA is observed at any point during that successful workflow.
- Final assistant content is visible, the composer is re-enabled, and no stale
  retry/error bubble remains.
- Safe backend diagnostics correlate the public session/turn IDs with completed
  attempts and contain no raw prompt, transcript, token, or provider payload.

### Task 12.1: Capture Release, Tenant, Budget, And Rollback Baseline

- **Location**:
  - `config/deploy.yml`
  - `config/deploy.staging.yml`
  - `.kamal/secrets.staging` and `.env.staging` as ignored local inputs only
  - `docs/deployment/staging-runbook.md`
- **Description**: Verify local and remote readiness before spending live LLM
  requests or replacing the staging container. Record the current deployed
  Kamal version for rollback, host resource headroom, Rails and Hub health,
  migration state, active tenant/origin, tenant route order, semantic readiness,
  and current daily OpenRouter attempt count.
- **Dependencies**: Sprint 11.
- **Acceptance Criteria**:
  - Worktree is clean and Sprint 11 commit `83cdb95` or its descendant is the
    deployment candidate.
  - `kamal`, Docker, SSH, registry access, and ignored staging secrets are
    available without printing secret values.
  - `http://82.39.186.26:34159` and `/up` on port `34160` are checked before
    deployment.
  - The current deployed version is recorded as the rollback target.
  - Live QA budget is sufficient for one message plus bounded internal
    retry/fallback attempts.
- **Validation**:
  - `mix precommit`
  - `npm --prefix assets run typecheck`
  - `kamal app details -d staging`
  - safe release eval for tenant, route, semantic, and attempt-count summaries
  - `curl -fsS http://82.39.186.26:34160/up`

### Task 12.2: Harden The Real Storefront Playwright Workflow

- **Location**:
  - `.qa/web/tests/widget-retry-state.spec.ts`
  - optional `.qa/web/tests/widget-live-workflow.spec.ts`
  - `.qa/web/playwright.config.ts`
  - `.qa/web/package.json`
- **Description**: Convert the current opt-in live case into a deterministic
  single-message Rails storefront smoke. Reuse the credentials already rendered
  by the storefront embed instead of requiring the widget token to be copied
  into test output or command history. Add in-frame observation that records
  whether `[data-action='retry-turn']` appears at any point from send until the
  successful terminal state.
- **Dependencies**: Task 12.1.
- **Acceptance Criteria**:
  - The test runs against the real Rails page and real iframe, not a mocked API.
  - The test sends exactly one synthetic QA prompt and never clicks manual retry.
  - A `MutationObserver` or equivalent bounded observer proves no retry CTA
    appears during a successful cycle, including while provider/runtime retries
    happen server-side.
  - The test confirms session creation and turn streaming use successful HTTP
    statuses without serializing authorization headers, tokens, or response
    bodies into reports.
  - The final assistant message is non-empty, the composer is enabled, and the
    successful message has no retry CTA.
  - Console errors, page errors, and failed requests are collected only as
    sanitized failure summaries.
  - Screenshots and traces are retained only on failure.
- **Validation**:
  - `npm --prefix assets run typecheck`
  - local mocked retry-state Playwright scenarios
  - one dry discovery run against the Rails page that does not send a message

### Task 12.3: Deploy The Candidate And Verify Release Health

- **Location**:
  - staging deployment through Kamal
  - `docs/deployment/staging-runbook.md`
- **Description**: Deploy the candidate using the documented direct-port
  maintenance window, run release migrations, and prove the active container is
  the intended commit before browser QA.
- **Dependencies**: Task 12.2.
- **Acceptance Criteria**:
  - The old staging version remains available as a rollback target.
  - The short direct-port maintenance window does not modify the Rails staging
    stack on port `34159`.
  - Release migrations complete successfully.
  - `/up` is healthy and the runtime `KAMAL_VERSION` matches the candidate.
  - Rails loads the newly deployed `embed.js` and iframe assets from the Hub.
- **Validation**:
  - `kamal app stop -d staging`
  - `kamal deploy -d staging`
  - `kamal app exec -d staging -p --reuse "bin/migrate"`
  - `curl -fsS http://82.39.186.26:34160/up`
  - safe release-version eval through the active container

### Task 12.4: Run Headless Rails Widget And Workflow QA

- **Location**:
  - `.qa/web/tests/staging-widget.spec.mjs`
  - live workflow test from Task 12.2
  - staging Rails and Hub URLs
- **Description**: Run the existing shell/responsive smoke, then run the
  one-message live workflow in Chromium. Use a short synthetic Spanish
  product-discovery prompt that exercises planner, catalog/tool evidence, and
  final answer without requesting cart, checkout, mutation, or support handoff.
- **Dependencies**: Task 12.3.
- **Acceptance Criteria**:
  - Storefront script, iframe, config request, launcher, panel, composer, and
    responsive placement pass.
  - The live message reaches a successful terminal state within the bounded
    timeout.
  - The retry CTA is never observed during the successful cycle.
  - The assistant answer is shopper-visible Spanish, grounded/read-only, and
    does not claim unsupported commerce mutations.
  - Public session and turn IDs may be captured for correlation; raw text,
    credentials, headers, provider payloads, and hidden reasoning are not.
- **Validation**:
  - compact Chromium storefront shell smoke
  - compact responsive smoke where the existing harness supports it
  - one opt-in live workflow smoke with failure-only artifacts

### Task 12.5: Correlate Browser Results With Safe Backend Diagnostics

- **Location**:
  - `ChatbotHubVe.AdminOperations.chat_session_audit/2`
  - `ChatbotHubVe.Operations.AssistantEvaluation.StagingAudit`
  - staging logs and attempt audit data
  - `docs/phase-50-sprint-12-staging-qa.md`
- **Description**: Inspect the QA session through tenant-scoped, allowlisted
  audit surfaces. Confirm the browser terminal state agrees with turn,
  workflow-step, LLM attempt, route fallback, and AgentMemory state.
- **Dependencies**: Task 12.4.
- **Acceptance Criteria**:
  - The audited session belongs to the expected tenant and Rails origin.
  - Turn status is completed and the assistant sequence exists.
  - Strict planner/final attempts show `LLM.AttemptRuntime`; native tool attempts
    remain in tool-call mode.
  - Any server-side retry/fallback is bounded and does not create a
    customer-visible retry CTA during the successful cycle.
  - Sampled logs contain no crash, unhandled exception, token-like value, raw
    prompt, raw transcript, or raw provider body.
  - The report includes only safe IDs, counts, statuses, durations, route labels,
    execution modes, token/cost totals, and artifact paths.
- **Validation**:
  - tenant-scoped release eval using the captured public session ID
  - compact staging log scan around the QA window
  - safe QA report review

### Task 12.6: Apply Bounded Fixes, Redeploy, And Re-Run

- **Location**:
  - narrow backend, API/SSE, or widget TypeScript files identified by Tasks
    12.4-12.5
  - related ExUnit/TypeScript/Playwright tests
- **Description**: Fix reproducible issues only when the correction is narrow
  and preserves the public widget and read-only e-commerce contracts. Re-run
  local tests, commit the Sprint, redeploy, and repeat the failed staging checks.
- **Dependencies**: Task 12.5 when defects are found.
- **Acceptance Criteria**:
  - Allowed fixes include small turn reconciliation, SSE terminal-state,
    retryability, timeout classification, origin/config, rendering, or widget
    state cleanup corrections.
  - Every behavior fix has focused regression coverage.
  - `mix precommit`, asset typecheck, and local retry-state QA pass before
    redeployment.
  - The final deployed Sprint 12 SHA passes Tasks 12.3-12.5.
  - If the fix requires a migration, public API/SSE shape change, new
    dependency, broad widget state-machine rewrite, provider-routing redesign,
    or multi-context refactor, stop and propose a new remediation Sprint before
    Sprint 13.
- **Validation**:
  - focused native tests
  - `mix precommit`
  - `npm --prefix assets run typecheck`
  - local Playwright retry-state smoke
  - redeployed staging browser QA

### Task 12.7: Record Go/No-Go For The Quality Audit

- **Location**:
  - `docs/phase-50-sprint-12-staging-qa.md`
  - `docs/deployment/staging-runbook.md`
- **Description**: Record the deployed commit, rollback version, commands,
  compact browser results, safe backend proof, defects/fixes, provider request
  count, and explicit decision on whether Sprint 13 may start.
- **Dependencies**: Tasks 12.1-12.6.
- **Acceptance Criteria**:
  - `GO` requires healthy deployment, green real-widget live QA, no transient
    retry CTA, safe backend correlation, and no unresolved critical/high issue.
  - `NO-GO` names the blocker, severity, reproducer, affected contract, and
    proposed new Sprint scope.
  - No secret, raw prompt, transcript, provider payload, or credential-bearing
    URL is included.
- **Validation**:
  - Sprint 12 report reviewed before Sprint 13 begins.

## Sprint 13: Quality Agent Audit, Fixes, And Final Deployment

**Goal**: Run an independent focused quality-agent audit over Phase 50 and the
real staging evidence, fix confirmed material issues, perform the final
deployment, rerun the real Rails widget smoke, and close the phase.

**Entry Gate**:

- Sprint 12 has a `GO` decision.
- The real widget live workflow passes without a transient retry CTA.
- No separate remediation Sprint is pending.

**Demo/Validation**:

- Quality findings lead with severity and file/line evidence.
- Critical/high findings are fixed or explicitly blocked.
- Local native, asset, and browser gates pass after fixes.
- The final audited application commit is active on staging.
- Rails storefront shell and one-message live workflow pass after the final
  deployment.

### Task 13.1: Run Focused Phase 50 Quality Agent Audit

- **Location**:
  - Phase 50 changed files and commits
  - `lib/chatbot_hub_ve/chat/**`
  - `lib/chatbot_hub_ve/llm/**`
  - `lib/chatbot_hub_ve/agent_memory/**`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation/**`
  - `assets/js/widget_frame/**`
  - `.qa/web/**`
  - deployment/runbook files and Sprint 12 report
- **Description**: Run a code-review-style autonomous production audit focused
  on prompt/manifest safety, tenant scoping, strict/tool execution separation,
  retry/fallback ownership, timeout and late-success reconciliation, browser
  token/origin boundaries, lifecycle cleanup, evaluation/report redaction,
  provider cost controls, deployment rollback, and dead legacy paths.
- **Dependencies**: Sprint 12 `GO`.
- **Acceptance Criteria**:
  - Findings are ordered by critical, high, medium, and low severity.
  - Each finding contains concrete evidence, impact, and recommended
    remediation.
  - The audit explicitly checks for raw prompt/content persistence, secret
    leakage, unscoped tenant queries, duplicate retry paths, mixed strict/tool
    requests, stale widget state, leaked timers/listeners/network work, and
    report cost double-counting.
  - False positives and accepted residual risks are labeled.
  - Broad cleanup ideas without a concrete defect are deferred.
- **Validation**:
  - `docs/phase-50-sprint-13-quality-audit.md`
  - primary-agent review of the independent audit findings

### Task 13.2: Triage And Implement Confirmed Audit Fixes

- **Location**:
  - narrow files identified by Task 13.1
  - related focused tests
- **Description**: Fix all confirmed critical/high findings and low-risk
  material medium findings. Keep the patch scoped to Phase 50 correctness,
  safety, and staging reliability.
- **Dependencies**: Task 13.1.
- **Acceptance Criteria**:
  - Critical/high findings are fixed or the Sprint is blocked with a concrete
    reason and rollback recommendation.
  - Medium findings are fixed when bounded; otherwise they are documented with
    owner and follow-up phase.
  - Low findings do not expand the Sprint.
  - Public widget routes, postMessage/SSE events, storage keys, API payloads,
    and the read-only e-commerce contract remain stable.
  - Every behavior, security, or accounting fix has regression coverage.
- **Validation**:
  - focused ExUnit/TypeScript/Playwright checks per finding
  - diff and secret-safety review

### Task 13.3: Run Final Local Regression Gates

- **Location**: repository-wide
- **Description**: Validate the audited candidate before replacing the Sprint
  12 staging release.
- **Dependencies**: Task 13.2.
- **Acceptance Criteria**:
  - `mix precommit` passes.
  - `npm --prefix assets run typecheck` passes.
  - Focused chat, LLM runtime, AgentMemory, evaluation, widget controller, and
    admin audit tests pass.
  - Local retry-state Playwright tests pass in Chromium.
  - Xref reports zero compile-connected cycles.
- **Validation**:
  - `mix precommit`
  - `npm --prefix assets run typecheck`
  - `mix xref graph --format stats --label compile-connected`
  - local `.qa/web` retry-state command

### Task 13.4: Deploy The Audited Candidate

- **Location**:
  - staging through Kamal
  - `docs/deployment/staging-runbook.md`
- **Description**: Deploy the final audited application commit, run migrations,
  verify health/version, and retain the Sprint 12 version for rollback. If the
  audit produces documentation only, verify the Sprint 12 application SHA is
  still active instead of creating a no-op direct-port outage.
- **Dependencies**: Task 13.3.
- **Acceptance Criteria**:
  - The final application commit is active on staging.
  - Migrations and `/up` pass.
  - The Rails app remains healthy and continues loading the Hub widget.
  - Rollback can restore the Sprint 12 release if final QA fails.
- **Validation**:
  - Kamal deploy/version checks
  - release migration command
  - Hub and Rails health checks

### Task 13.5: Run Final Rails Widget And Backend Confirmation

- **Location**:
  - `.qa/web` staging shell and live workflow tests
  - tenant-scoped staging audit/log surfaces
- **Description**: Repeat the Sprint 12 real Rails storefront QA against the
  audited release and compare safe runtime diagnostics with the Sprint 12
  baseline.
- **Dependencies**: Task 13.4.
- **Acceptance Criteria**:
  - Storefront shell/responsive smoke passes.
  - One live synthetic widget message completes.
  - No retry CTA appears during or after the successful cycle.
  - Strict/tool execution modes, route fallback, AgentMemory, token/cost, and
    terminal turn state remain coherent.
  - Sampled logs and reports remain free of secrets and raw sensitive content.
- **Validation**:
  - compact Playwright result
  - tenant-scoped safe audit summary
  - compact log scan

### Task 13.6: Close And Archive Phase 50

- **Location**:
  - `docs/plans/phase-50-llm-prompt-runtime-architecture-plan.md`
  - `docs/archive/phase-50-llm-prompt-runtime-architecture-plan.md`
  - `docs/next-integration-roadmap.md`
  - `docs/deployment/staging-runbook.md`
  - Sprint 12 and Sprint 13 report artifacts
- **Description**: Record final deployed SHA, validation counts, browser result,
  audit findings/remediation, rollback version, residual risks, and production
  readiness. Mark Phase 50 complete and archive the plan only after final
  staging confirmation.
- **Dependencies**: Task 13.5.
- **Acceptance Criteria**:
  - Roadmap and runbook agree on final status and deployed SHA.
  - Phase 50 is archived only after all Sprint 13 gates pass.
  - Remaining non-blocking risks have explicit follow-up ownership.
  - The Sprint has one final commit and a clean worktree.
- **Validation**:
  - documentation review
  - `git status --short`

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
- For Sprint 12 and Sprint 13 staging closure:
  - run local deterministic retry-state QA before each deploy,
  - run storefront shell/responsive checks before live LLM usage,
  - send one synthetic live message per final validation cycle,
  - prove the retry CTA never appears during a successful workflow,
  - correlate only safe public IDs and aggregate backend diagnostics,
  - rerun live QA after any fix or final audit deploy.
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
- Direct-port Kamal deploys require a short Hub maintenance window. Mitigation:
  record the active version first, leave Rails untouched, retain containers, and
  verify rollback before deploying.
- A transient retry CTA can disappear before a final-state assertion notices
  it. Mitigation: observe DOM mutations for the whole live workflow.
- Storefront HTML contains the low-privilege widget token by design. Mitigation:
  let the browser consume the rendered embed, redact the attribute immediately
  when inspected, and never print or persist it in reports/artifacts.
- Live provider behavior can be flaky. Mitigation: distinguish bounded
  server-side retry/fallback from widget-visible failure, cap reruns, and use
  safe backend diagnostics before changing code.
- Quality-agent scope can expand into unrelated cleanup. Mitigation: accept only
  findings tied to Phase 50 correctness, security, staging reliability, or a
  concrete maintainability blocker.

## Rollback Plan

- PromptSpec and prompt wording changes can be rolled back Sprint-by-Sprint by
  restoring `PromptBuilder` delegation to the previous builder path.
- Safe manifest changes can be rolled back by restoring prior manifest schema in
  development data only; do not reintroduce raw prompt persistence after security
  tests pass unless explicitly approved.
- Do not restore the removed duplicate strict-retry path as a rollback.
  Runtime regressions should roll back the complete staged release to the
  recorded known-good Kamal version, then receive a focused forward fix.
- AgentMemory query-plan changes can be disabled by falling back to the existing
  priority/token selection path.
- Widget retry QA can be kept even if the TypeScript correction is rolled back.
- Staging QA changes can be disabled by omitting staging env vars.
- Sprint 12 and Sprint 13 deployments can roll back to the recorded Kamal
  version with `kamal rollback <version> -d staging`.
- If Rails remains healthy but the Hub widget release is defective, roll back
  the Hub container first; do not modify the Rails stack or rotate credentials
  unless evidence identifies a credential/configuration defect.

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
- Sprint 12 staging remediation requires a migration, public widget API/SSE
  contract change, new dependency, broad widget state-machine rewrite,
  provider-routing redesign, or multi-context architecture change. In that
  case, stop before Sprint 13 and revise this plan with a dedicated remediation
  Sprint; renumber the quality-audit Sprint if necessary.
