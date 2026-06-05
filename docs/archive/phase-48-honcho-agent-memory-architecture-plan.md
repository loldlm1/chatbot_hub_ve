# Plan: Phase 48 Honcho-Inspired AgentMemory Architecture

**Generated**: 2026-06-03
**Archived**: 2026-06-04
**Status**: Completed and archived after Sprint 13 staging/runtime QA. Follow-up
runtime retry unification is tracked separately in
`docs/archive/phase-49-unified-llm-attempt-runtime-plan.md`.

**Estimated Complexity**: Critical / Security-Sensitive

## Overview

Phase 48 replaces the current planner-owned memory and separate context
compaction model with an Elixir-native `AgentMemory` architecture inspired by
Honcho's efficient memory loop: store safe events, reason asynchronously, query
derived memory, and inject token-budgeted context into later LLM calls.

This plan does not add Honcho as a runtime dependency and does not introduce an
external memory provider abstraction. The cloned Honcho repository at
`/home/loldlm/python_projects/honcho` is an architectural reference only. The
app remains authoritative for all memory, summaries, conclusions, prompt
manifests, retention, tenant scoping, and LLM audit data.

The core change is ownership separation:

- The planner decides the current turn action and next workflow phase.
- `AgentMemory` derives and validates memory from completed safe turns.
- `ContextAssembler` selects summaries, recent messages, conclusions, peer
  cards, assistant commitments, negative findings, and RAG/live facts within a
  token budget.
- Compaction becomes one `AgentMemory` context product instead of a separate
  emergency prompt-shortening path.

Because this plan touches migrations, tenant isolation, LLM calls, Oban jobs,
prompt construction, retention, and removal of existing memory services, execute
one Sprint per batch. Complete validation and create one commit per Sprint
before continuing.

## Architecture Reference

Honcho concepts to copy into Phoenix-native code:

- Store messages/events first, then run background reasoning.
- Use peer/session/message identity as the memory base model.
- Use separate reasoning products: explicit observations, conclusions,
  contradictions, peer cards, summaries, and token-budget context.
- Use asynchronous workers for derivation and summaries.
- Use narrow LLM contracts for memory extraction and summary generation instead
  of letting the user-facing planner mutate memory.
- Use context assembly that accounts for representation/card/summary tokens
  before selecting recent messages.

Local Honcho files to inspect during implementation:

- `/home/loldlm/python_projects/honcho/README.md`
- `/home/loldlm/python_projects/honcho/src/models.py`
- `/home/loldlm/python_projects/honcho/src/deriver/enqueue.py`
- `/home/loldlm/python_projects/honcho/src/deriver/deriver.py`
- `/home/loldlm/python_projects/honcho/src/deriver/prompts.py`
- `/home/loldlm/python_projects/honcho/src/utils/summarizer.py`
- `/home/loldlm/python_projects/honcho/src/routers/sessions.py`
- `/home/loldlm/python_projects/honcho/src/utils/representation.py`
- `/home/loldlm/python_projects/honcho/sdks/python/src/honcho/session_context.py`

## Prerequisites

- Read `AGENTS.md`, `docs/architecture.md`, `docs/security.md`, and
  `docs/planner-execution-discipline.md` before implementation.
- Keep the first e-commerce contract read-only.
- Keep browser widget tokens, integration/admin credentials, provider prompts,
  raw customer text, authorization headers, and raw provider payloads out of
  memory tables, logs, telemetry, LiveView assigns, and errors.
- Use app-owned Postgres only for accepted memory.
- Use existing `ChatbotHubVe.LLM` provider boundary for LLM-backed memory jobs.
- Use Oban for durable memory derivation, summary, dream/consolidation, and
  pruning jobs.
- Do not add a new external memory service, SDK, or provider abstraction.

## Sprint 1: Memory Architecture Contracts And Eval Harness

**Goal**: Define the Phase 48 architecture in code-facing contracts and create a
repeatable eval harness before replacing behavior.

**Demo/Validation**:

- Run the new memory eval tests against fixtures without calling a live LLM.
- Verify the plumbing-style follow-up case fails under the current baseline or
  is marked as a known regression target.
- Verify no production code path changes yet.

### Task 1.1: Document Phase 48 Module Map

- **Location**: `docs/architecture.md`, `docs/security.md`
- **Description**: Add a concise `AgentMemory` section that defines
  `MemoryIngestor`, `MemoryDeriver`, `MemoryValidator`, `MemoryStore`,
  `ContextAssembler`, `MemoryGuard`, and `MemoryPruner`.
- **Dependencies**: None
- **Acceptance Criteria**:
  - Architecture docs state that planner outputs may include memory candidates
    but cannot directly mutate durable/session memory.
  - Security docs state that `AgentMemory` consumes only redacted messages and
    safe tool/product events.
  - Docs state no Honcho runtime dependency and no external memory provider.
- **Validation**:
  - Proofread changed docs.
  - `mix format --check-formatted` is not required for Markdown-only edits.

### Task 1.2: Add Memory Eval Fixture Format

- **Location**:
  - `test/support/fixtures/agent_memory/`
  - `test/chatbot_hub_ve/agent_memory/eval_fixture_test.exs`
- **Description**: Define JSON or Elixir fixture cases for memory scenarios:
  transcript messages, expected commitments, expected current intent, expected
  rejected memory patches, and expected context layers.
- **Dependencies**: Task 1.1
- **Acceptance Criteria**:
  - Fixtures include at least 10 cases:
    - plumbing follow-up with "todas las que mencionaste"
    - yes/no clarification follow-up
    - topic change that is explicit and valid
    - topic drift that must be rejected
    - negative catalog finding retention
    - repeated assistant product list
    - contradiction/correction
    - durable preference extraction
    - stale prior topic should not dominate current turn
    - compacted long-session context
  - Tests parse fixtures and assert required fields are present.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/eval_fixture_test.exs`

### Task 1.3: Add Baseline Prompt Manifest Eval Reader

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/evals/fixture.ex`
  - `lib/chatbot_hub_ve/agent_memory/evals/baseline.ex`
  - `test/chatbot_hub_ve/agent_memory/baseline_eval_test.exs`
- **Description**: Add test-only or internal helpers that can convert a fixture
  transcript into the current prompt manifest shape without changing runtime
  behavior.
- **Dependencies**: Task 1.2
- **Acceptance Criteria**:
  - Eval helper can represent current recent-message windows, memory, summary,
    recall status, and expected failure labels.
  - No live provider calls are made.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/baseline_eval_test.exs`

## Sprint 2: AgentMemory Data Model

**Goal**: Add tenant-scoped Postgres tables and Ecto schemas for app-owned
memory products, without wiring them into the chat runtime yet.

**Demo/Validation**:

- Run migrations and schema tests.
- Verify cross-tenant records cannot be queried through context functions.
- Verify retention metadata is explicit on all memory products that may contain
  redacted conversational data.

### Task 2.1: Create AgentMemory Migrations

- **Location**: `priv/repo/migrations/*_create_agent_memory_tables.exs`
- **Description**: Create tables for:
  - `agent_memory_peers`
  - `agent_memory_sessions`
  - `agent_memory_events`
  - `agent_memory_observations`
  - `agent_memory_conclusions`
  - `agent_memory_peer_cards`
  - `agent_memory_session_summaries`
  - `agent_memory_context_manifests`
  - `agent_memory_reasoning_attempts`
- **Dependencies**: Sprint 1
- **Acceptance Criteria**:
  - Every table has `tenant_id`.
  - Session-linked tables include `chat_session_id` when applicable.
  - Event and observation rows include source message sequence ranges or source
    message IDs.
  - Unique constraints prevent duplicate ingestion by tenant/session/source.
  - Indexes support tenant/session/context retrieval and pruning.
  - No table stores raw prompts, provider envelopes, tokens, credentials, or raw
    unredacted messages.
- **Validation**:
  - `mix ecto.migrate`
  - Review migration for locks, defaults, indexes, and rollback behavior.

### Task 2.2: Add AgentMemory Schemas And Changesets

- **Location**: `lib/chatbot_hub_ve/agent_memory/*.ex`
- **Description**: Add schemas and changesets for each new table. Use bounded
  fields, enum validation, source/provenance validation, and retention metadata.
- **Dependencies**: Task 2.1
- **Acceptance Criteria**:
  - Changesets enforce tenant/session/source fields.
  - Observations support levels: `explicit`, `deductive`, `inductive`,
    `contradiction`, `commitment`, `negative_finding`.
  - Peer cards support durable entry types: `identity`, `preference`, `trait`,
    `instruction`, with max item count.
  - Summaries support `short`, `long`, and `current_state`.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/*_test.exs`

### Task 2.3: Add Tenant-Scoped Store Context

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory.ex`
  - `lib/chatbot_hub_ve/agent_memory/store.ex`
  - `test/chatbot_hub_ve/agent_memory/store_test.exs`
- **Description**: Add context functions to upsert peers/sessions, append safe
  events, create observations/conclusions/summaries, retrieve by tenant/session,
  and prune expired records.
- **Dependencies**: Task 2.2
- **Acceptance Criteria**:
  - All functions accept trusted tenant scope or tenant-owned structs, not raw
    unverified tenant IDs from params.
  - Tests prove cross-tenant data is not returned.
  - Upserts are idempotent for repeated event ingestion.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/store_test.exs`

## Sprint 3: Safe Event Ingestion And Oban Queue

**Goal**: Persist completed safe chat turns as `AgentMemory` events and enqueue
reasoning jobs after the user-facing turn is complete.

**Demo/Validation**:

- Submit or simulate a chat turn and verify memory events are written after
  redacted messages exist.
- Verify the chat response path does not wait on memory derivation.

### Task 3.1: Add Memory Event Builder

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/event_builder.ex`
  - `test/chatbot_hub_ve/agent_memory/event_builder_test.exs`
- **Description**: Convert completed user/assistant turns into safe events:
  redacted user message, redacted assistant message, grounding/public citation
  metadata, negative findings, selected products, and workflow outcome.
- **Dependencies**: Sprint 2
- **Acceptance Criteria**:
  - Builder rejects raw/unsafe fields.
  - Builder includes source sequence range and source hashes.
  - Builder emits no provider prompt/body/raw response.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/event_builder_test.exs`

### Task 3.2: Add Memory Ingestion Worker

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/workers/ingest_turn_worker.ex`
  - Oban config if a new queue is needed
  - `test/chatbot_hub_ve/agent_memory/workers/ingest_turn_worker_test.exs`
- **Description**: Add an Oban worker that persists memory events idempotently
  from completed turn IDs.
- **Dependencies**: Task 3.1
- **Acceptance Criteria**:
  - Worker resolves tenant/session from stored chat records.
  - Worker is idempotent for retry and duplicate enqueue.
  - Worker logs only safe metadata.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/workers/ingest_turn_worker_test.exs`

### Task 3.3: Enqueue Memory Ingestion After Completed Turns

- **Location**:
  - `lib/chatbot_hub_ve/chat/runtime/final_answer_phase.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planned_workflow.ex`
  - `lib/chatbot_hub_ve/chat/turn_lifecycle.ex`
  - exact files confirmed during implementation
- **Description**: Enqueue memory ingestion after assistant message persistence
  and turn completion.
- **Dependencies**: Task 3.2
- **Acceptance Criteria**:
  - User-facing response does not depend on memory worker completion.
  - Failed/cancelled turns do not create normal assistant-memory events unless
    explicitly safe and useful.
  - Existing widget API response shape is unchanged.
- **Validation**:
  - Focused chat runtime tests for completed and failed turns.

## Sprint 4: LLM-Backed Memory Derivation Attempts

**Goal**: Add specialist LLM attempts for memory derivation, separate from
planner/final-answer attempts.

**Demo/Validation**:

- Run fake-provider tests that derive explicit observations and assistant
  commitments from fixture transcripts.
- Verify derivation attempts are audited separately and do not expose raw data.

### Task 4.1: Define Memory Derivation Contract

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/contracts/memory_derivation_contract.ex`
  - `test/chatbot_hub_ve/agent_memory/contracts/memory_derivation_contract_test.exs`
- **Description**: Define strict structured output for explicit observations,
  assistant commitments, negative findings, candidate conclusions, candidate
  peer-card entries, contradictions, and source references.
- **Dependencies**: Sprint 3
- **Acceptance Criteria**:
  - Every output item requires source event/message references.
  - Contract distinguishes user-stated facts from assistant commitments.
  - Contract cannot set planner fields or workflow actions.
- **Validation**:
  - Contract parsing tests with valid and invalid outputs.

### Task 4.2: Add Memory Reasoning Attempt Records

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/reasoning_attempt.ex`
  - `lib/chatbot_hub_ve/agent_memory/reasoning_attempts.ex`
  - migration from Sprint 2 if fields need adjustment
  - tests under `test/chatbot_hub_ve/agent_memory/`
- **Description**: Store safe metadata for memory LLM calls: tenant, session,
  source range, attempt type, provider/model, status, token estimates, schema
  hash, output hash, sanitized structured output, and retention deadline.
- **Dependencies**: Task 4.1
- **Acceptance Criteria**:
  - No raw provider request/response/prompt is persisted.
  - Attempt types include `memory_derivation`, `memory_validation`, `summary`,
    and `dream`.
  - Retention matches structured-output audit posture.
- **Validation**:
  - Focused reasoning attempt tests.

### Task 4.3: Implement Memory Deriver Worker

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/workers/derive_memory_worker.ex`
  - `lib/chatbot_hub_ve/agent_memory/deriver.ex`
  - `lib/chatbot_hub_ve/agent_memory/prompts/memory_deriver.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/workers/`
- **Description**: Process batches of memory events using the existing LLM
  boundary and fake provider tests. Follow Honcho's narrow deriver pattern:
  extract atomic supported observations and commitments, not user-visible
  answers.
- **Dependencies**: Task 4.2
- **Acceptance Criteria**:
  - Batches are token-bounded.
  - Worker does not hold DB transactions across LLM calls.
  - Derivation can be disabled in config for tests or emergency rollback.
  - Accepted outputs are stored only after validation in later Sprint 5.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/workers/derive_memory_worker_test.exs`

## Sprint 5: Memory Validation And Guardrails

**Goal**: Validate candidate memory before persistence and reject unsupported
topic drift, contradictions, unsafe fields, and missing provenance.

**Demo/Validation**:

- Run eval suite and verify hallucinated school-supply drift is rejected in a
  plumbing fixture.
- Verify unsupported memory candidates are quarantined, not injected.

### Task 5.1: Add Deterministic Provenance Validator

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/validator.ex`
  - `test/chatbot_hub_ve/agent_memory/validator_test.exs`
- **Description**: Validate schema, source references, tenant/session ownership,
  retention class, privacy class, and field limits.
- **Dependencies**: Sprint 4
- **Acceptance Criteria**:
  - Candidate without valid source is rejected.
  - Candidate containing unsafe terms such as raw token-like values is rejected
    or redacted according to existing redactor rules.
  - Literal `"none"` is not accepted as a durable/unresolved memory value.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/validator_test.exs`

### Task 5.2: Add LLM Semantic Validation Contract

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/contracts/memory_validation_contract.ex`
  - `lib/chatbot_hub_ve/agent_memory/prompts/memory_validator.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/contracts/`
- **Description**: Add a narrow LLM contract to judge whether candidate memory is
  supported, contradicted, stale, or ambiguous against cited redacted source
  events.
- **Dependencies**: Task 5.1
- **Acceptance Criteria**:
  - Validation output is structured and auditable.
  - Validator cannot create new memory content.
  - High-risk categories include topic changes, durable preferences,
    contradictions, commitments, and current intent.
- **Validation**:
  - Fake-provider tests for accepted, rejected, and ambiguous candidates.

### Task 5.3: Persist Accepted Memory And Quarantine Rejected Candidates

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/acceptance.ex`
  - `lib/chatbot_hub_ve/agent_memory/store.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/acceptance_test.exs`
- **Description**: Store accepted observations/conclusions/commitments/peer-card
  entries and preserve rejected candidates as safe audit metadata only.
- **Dependencies**: Task 5.2
- **Acceptance Criteria**:
  - Accepted memory has source references, confidence, status, and retention.
  - Rejected candidates are never returned by context queries.
  - Cross-tenant acceptance is impossible.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/acceptance_test.exs`

## Sprint 6: Summaries, Peer Cards, And Dream Consolidation

**Goal**: Add Honcho-like memory products for long-running sessions and durable
peer understanding.

**Demo/Validation**:

- Run summary and peer-card tests without live providers.
- Verify summaries cover prior summary plus new source range.
- Verify peer cards only store durable facts, not transient topics.

### Task 6.1: Add Recursive Summary Worker

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/workers/summarize_session_worker.ex`
  - `lib/chatbot_hub_ve/agent_memory/summarizer.ex`
  - `lib/chatbot_hub_ve/agent_memory/prompts/session_summary.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/summarizer_test.exs`
- **Description**: Replace current compaction summary generation with short,
  long, and current-state summaries generated from previous summary plus
  messages/events after the summary source range.
- **Dependencies**: Sprint 5
- **Acceptance Criteria**:
  - Summary jobs run asynchronously when configured thresholds are met.
  - Required synchronous summary generation is reserved only for emergency
    token-budget paths.
  - Summaries store source sequence range and token estimates.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/summarizer_test.exs`

### Task 6.2: Add Peer Card Derivation

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/peer_card.ex`
  - `lib/chatbot_hub_ve/agent_memory/prompts/peer_card_deriver.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/peer_card_test.exs`
- **Description**: Derive compact durable peer-card entries from accepted memory,
  constrained to identity, preference, trait, and instruction categories.
- **Dependencies**: Task 6.1
- **Acceptance Criteria**:
  - Peer cards have max item count and replacement/merge policy.
  - Transient session topics are rejected.
  - Entries have source provenance.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/peer_card_test.exs`

### Task 6.3: Add Dream Consolidation Worker

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/workers/dream_worker.ex`
  - `lib/chatbot_hub_ve/agent_memory/dreamer.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/dreamer_test.exs`
- **Description**: Add delayed consolidation over accepted observations to
  dedupe, detect contradictions, promote durable conclusions, and refresh peer
  cards.
- **Dependencies**: Task 6.2
- **Acceptance Criteria**:
  - Dream jobs are delayed/cancellable on new activity.
  - Dream jobs are idempotent and tenant-scoped.
  - Dream jobs do not block chat turns.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/dreamer_test.exs`

## Sprint 7: ContextAssembler Replacement For Compaction

**Goal**: Replace current prompt-window and compaction assembly with
`AgentMemory.ContextAssembler`.

**Demo/Validation**:

- Build context for eval fixtures and verify selected layers fit token budget.
- Verify recent commitments resolve follow-up turns.

### Task 7.1: Implement Context Layer Types

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/context_layer.ex`
  - `lib/chatbot_hub_ve/agent_memory/context_budget.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/context_layer_test.exs`
- **Description**: Define context layers for system-independent memory:
  summary, current state, peer card, commitments, relevant conclusions,
  contradictions, negative findings, recent transcript, recall, RAG, and
  workflow state.
- **Dependencies**: Sprint 6
- **Acceptance Criteria**:
  - Layers include source metadata and token estimates.
  - Layers can be rendered as XML-safe prompt sections.
  - Layers do not include raw prompts or secrets.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/context_layer_test.exs`

### Task 7.2: Implement Token-Budget Context Assembler

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/context_assembler.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/context_assembler_test.exs`
- **Description**: Select memory layers and recent messages under planner,
  tool-orchestrator, and final-answer budgets.
- **Dependencies**: Task 7.1
- **Acceptance Criteria**:
  - Summary/peer-card/conclusion tokens are counted before recent messages.
  - Follow-up/anaphora turns prioritize commitments and recent assistant lists.
  - Budget overflow degrades deterministically and records omissions in context
    manifest metadata.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/context_assembler_test.exs`

### Task 7.3: Replace CompactionCoordinator Runtime Usage

- **Location**:
  - `lib/chatbot_hub_ve/chat/compaction_coordinator.ex`
  - `lib/chatbot_hub_ve/chat/compaction_policy.ex`
  - `lib/chatbot_hub_ve/chat/prompt_window_policy.ex`
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - runtime files confirmed during implementation
- **Description**: Route prompt context preparation through
  `AgentMemory.ContextAssembler` and stop using the old compaction path for new
  turns.
- **Dependencies**: Task 7.2
- **Acceptance Criteria**:
  - Existing prompt manifests include new context-layer metadata.
  - Required emergency summary behavior has an equivalent path.
  - Old compaction modules are unused after this Sprint or marked for deletion in
    Sprint 10.
- **Validation**:
  - Focused prompt builder/runtime tests.
  - Eval fixtures for compacted long-session context.

## Sprint 8: Planner Contract Narrowing

**Goal**: Remove planner authority to mutate memory and make planner consume
`AgentMemory` context as read-only evidence.

**Demo/Validation**:

- Planner structured output no longer contains accepted memory patch fields.
- The eval suite rejects topic drift and resolves commitment follow-ups.

### Task 8.1: Replace Planner Memory Patch Contract

- **Location**:
  - `lib/chatbot_hub_ve/chat/memory_patch.ex`
  - `lib/chatbot_hub_ve/chat/planner_decision.ex`
  - `lib/chatbot_hub_ve/llm/structured_output_contract.ex`
  - planner schema/prompt files confirmed during implementation
- **Description**: Remove or ignore planner-owned memory mutation fields. Replace
  them with non-persistent planner annotations such as `follow_up_reference`,
  `current_intent`, `tool_objective`, and `evidence_gap`.
- **Dependencies**: Sprint 7
- **Acceptance Criteria**:
  - Planner cannot directly write `conversation_goal`, durable facts, peer-card
    entries, or unresolved memory fields.
  - Historical audit normalization remains safe for old rows.
  - New planner output is backward-compatible only where needed for old audit
    display, not for runtime memory mutation.
- **Validation**:
  - Planner contract tests.
  - Structured output audit tests.

### Task 8.2: Add Planner Read-Only Memory Context

- **Location**:
  - `lib/chatbot_hub_ve/chat/prompt_builder.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - tests under `test/chatbot_hub_ve/chat/`
- **Description**: Inject `AgentMemory` context layers into planner prompts as
  read-only evidence with explicit instructions not to mutate memory.
- **Dependencies**: Task 8.1
- **Acceptance Criteria**:
  - Planner sees commitments and current state for follow-ups.
  - Planner output records which context layers were used.
  - Planner cannot cause persistence except through normal completed-turn event
    ingestion.
- **Validation**:
  - Focused planner prompt tests.

### Task 8.3: Add Planner-Only Answer Guard

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/memory_guard.ex`
  - `lib/chatbot_hub_ve/chat/runtime/planner_phase.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/memory_guard_test.exs`
- **Description**: Guard visible planner-only clarifications and direct answers
  against unsupported topic drift using recent transcript, commitments, and
  current memory context.
- **Dependencies**: Task 8.2
- **Acceptance Criteria**:
  - Plumbing-to-school-supplies drift is blocked in fixture tests.
  - Ambiguous follow-ups ask a domain-consistent clarification.
  - Guard can fail closed with safe retryable error if validation cannot run.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/memory_guard_test.exs`

## Sprint 9: Retrieval, Search, And Perspective Support

**Goal**: Add Honcho-like query surfaces for memory retrieval without external
services.

**Demo/Validation**:

- Query session-scoped and peer-scoped memory through context functions.
- Verify observer/observed perspective is represented in data and tests.

### Task 9.1: Add Memory Search

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/search.ex`
  - tests under `test/chatbot_hub_ve/agent_memory/search_test.exs`
- **Description**: Add tenant-scoped retrieval over accepted observations and
  conclusions using existing Postgres full-text search and optional `pgvector`
  embeddings where locally supported.
- **Dependencies**: Sprint 8
- **Acceptance Criteria**:
  - Search supports session scope, peer scope, observation level, and source
    ranges.
  - Search never crosses tenants.
  - Search has deterministic fallback when embeddings are unavailable.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/search_test.exs`

### Task 9.2: Add Observer/Observed Perspective Model

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/peer.ex`
  - `lib/chatbot_hub_ve/agent_memory/conclusion.ex`
  - store/search tests
- **Description**: Model self-representation and assistant/store perspective as
  observer/observed pairs. Keep default simple, but preserve schema support for
  future multi-agent perspective.
- **Dependencies**: Task 9.1
- **Acceptance Criteria**:
  - Shopper self-observations and assistant-observed shopper conclusions are
    distinct where needed.
  - Default widget flow uses a predictable observer/observed mapping.
  - Tests prove perspective filters work.
- **Validation**:
  - Focused store/search perspective tests.

### Task 9.3: Add Memory Query API For Internal Runtime

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory.ex`
  - `test/chatbot_hub_ve/agent_memory/query_test.exs`
- **Description**: Add internal API functions equivalent to Honcho's context,
  representation, peer-card, and conclusion query surfaces.
- **Dependencies**: Task 9.2
- **Acceptance Criteria**:
  - Runtime can request prompt-ready context without knowing storage details.
  - Admin/debug code can inspect safe memory products without raw transcript
    exposure.
  - No public browser route is added in this Sprint.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/query_test.exs`

## Sprint 10: Remove Old Memory And Compaction Services

**Goal**: Delete replaced services and simplify the chat runtime around the new
`AgentMemory` boundary.

**Demo/Validation**:

- `rg` shows old services are gone or only referenced in historical docs.
- Chat runtime tests pass through the new memory/context path.

### Task 10.1: Delete Planner-Owned Memory Modules

- **Location**:
  - `lib/chatbot_hub_ve/chat/memory.ex`
  - `lib/chatbot_hub_ve/chat/memory_coordinator.ex`
  - `lib/chatbot_hub_ve/chat/memory_patch.ex`
  - `lib/chatbot_hub_ve/chat/session_memory.ex`
  - related tests and migrations only after safe replacement
- **Description**: Remove old memory modules and update callers to use
  `AgentMemory`.
- **Dependencies**: Sprint 9
- **Acceptance Criteria**:
  - No runtime module depends on old planner memory patches.
  - Obsolete tests are removed or rewritten against `AgentMemory`.
  - Historical database tables are either dropped in a migration or retained
    only if needed for development data migration, with explicit rationale.
- **Validation**:
  - `rg "MemoryPatch|SessionMemory|MemoryCoordinator|Chat\\.Memory" lib test`
  - Focused chat runtime tests.

### Task 10.2: Delete Old Compaction Modules

- **Location**:
  - `lib/chatbot_hub_ve/chat/compaction_coordinator.ex`
  - `lib/chatbot_hub_ve/chat/compaction_policy.ex`
  - `lib/chatbot_hub_ve/chat/local_compactor.ex`
  - `lib/chatbot_hub_ve/chat/session_summary.ex`
  - `lib/chatbot_hub_ve/chat/session_summary_contract.ex`
  - `lib/chatbot_hub_ve/chat/summary_prompt_builder.ex`
  - related tests and migrations only after safe replacement
- **Description**: Remove old compaction path after `ContextAssembler` and
  `AgentMemory` summaries fully replace it.
- **Dependencies**: Task 10.1
- **Acceptance Criteria**:
  - Prompt building no longer calls old compaction code.
  - New summaries/context manifests cover old audit needs.
  - Emergency budget overflow behavior is covered by tests.
- **Validation**:
  - `rg "Compaction|LocalCompactor|SessionSummary|SummaryPromptBuilder" lib test`
  - Focused prompt/context tests.

### Task 10.3: Drop Or Migrate Old Memory Tables

- **Location**: `priv/repo/migrations/*_remove_old_chat_memory_tables.exs`
- **Description**: Remove obsolete development-stage tables once app code no
  longer depends on them.
- **Dependencies**: Task 10.2
- **Acceptance Criteria**:
  - Migration handles development/staging data intentionally.
  - Rollback recreates removed tables only if practical, or documents
    irreversible development cleanup.
  - No retained table contains permanent full transcripts.
- **Validation**:
  - `mix ecto.migrate`
  - `mix ecto.rollback --step 1` where practical in dev/test.

## Sprint 11: Observability, Retention, And Admin-Safe Debugging

**Goal**: Make the new memory system operable without exposing sensitive data.

**Demo/Validation**:

- Inspect safe memory status and queue health through existing admin/debug
  mechanisms or internal tests.
- Verify pruning removes expired memory attempts/events.

### Task 11.1: Add Telemetry And Usage Events

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/telemetry.ex`
  - relevant `Usage` integration files
  - tests under `test/chatbot_hub_ve/agent_memory/telemetry_test.exs`
- **Description**: Emit allowlisted metadata for memory ingestion, derivation,
  validation, summary, dream, context assembly, and pruning.
- **Dependencies**: Sprint 10
- **Acceptance Criteria**:
  - Telemetry contains tenant/session IDs, statuses, counts, token estimates,
    latency, provider/model, and safe error classes only.
  - No raw messages, prompts, credentials, provider payloads, or tokens are
    emitted.
- **Validation**:
  - Telemetry tests with unsafe payload assertions.

### Task 11.2: Add Retention And Pruning Worker

- **Location**:
  - `lib/chatbot_hub_ve/agent_memory/workers/prune_memory_worker.ex`
  - scheduler/Oban config if needed
  - tests under `test/chatbot_hub_ve/agent_memory/workers/prune_memory_worker_test.exs`
- **Description**: Prune expired memory events, rejected candidates, reasoning
  attempts, stale context manifests, and other short-retention records while
  preserving allowed summaries/usage metrics.
- **Dependencies**: Task 11.1
- **Acceptance Criteria**:
  - Pruning is tenant-safe and idempotent.
  - Default retention matches `docs/security.md`.
  - Pruning never deletes active data needed by accepted memory without an
    explicit retention policy.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/workers/prune_memory_worker_test.exs`

### Task 11.3: Add Admin-Safe Memory Inspection

- **Location**:
  - existing admin LiveView/context files determined during implementation
  - tests under `test/chatbot_hub_ve_web/live/` if UI is added
- **Description**: Add a safe admin/debug view or context-level inspection API
  for memory status, queue status, summaries, conclusions, and rejected candidate
  counts.
- **Dependencies**: Task 11.2
- **Acceptance Criteria**:
  - Admin display is tenant-aware.
  - It does not render full transcripts, raw prompts, provider payloads, tokens,
    or credentials.
  - If browser-facing UI changes are made, run browser QA per `AGENTS.md`.
- **Validation**:
  - Focused LiveView/context tests.
  - Browser QA if UI is changed.

## Sprint 12: Quality Gate, Eval Suite, And Documentation Closure

**Goal**: Prove Phase 48 improves memory quality and leaves the codebase clean.

**Demo/Validation**:

- Full eval suite passes.
- `mix precommit` passes.
- Documentation reflects the final architecture and removed old services.

### Task 12.1: Expand AgentMemory Eval Suite

- **Location**:
  - `test/support/fixtures/agent_memory/`
  - `test/chatbot_hub_ve/agent_memory/eval_suite_test.exs`
- **Description**: Expand to 20+ scenarios covering e-commerce support,
  follow-ups, anaphora, contradictions, long sessions, negative findings, topic
  changes, stale memory, and context budget pressure.
- **Dependencies**: Sprint 11
- **Acceptance Criteria**:
  - Eval suite includes objective expected memory/context outputs.
  - Failed historical plumbing QA case is represented as a fixture, while manual
    staging QA remains optional.
  - Tests run with fake providers by default.
- **Validation**:
  - `mix test test/chatbot_hub_ve/agent_memory/eval_suite_test.exs`

### Task 12.2: Update Project Documentation

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/llm-provider-evaluation.md`
  - `README.md` if needed
- **Description**: Replace old memory/compaction descriptions with final Phase
  48 architecture, retention behavior, LLM attempt types, and eval strategy.
- **Dependencies**: Task 12.1
- **Acceptance Criteria**:
  - Docs no longer claim planner memory patches own continuity.
  - Docs explain AgentMemory reasoning attempts and context assembly.
  - Docs mention Honcho only as an architectural influence if relevant, not as a
    runtime dependency.
- **Validation**:
  - Proofread docs.

### Task 12.3: Run Final Quality Gate

- **Location**: whole project
- **Description**: Run project validation and review the final diff.
- **Dependencies**: Task 12.2
- **Acceptance Criteria**:
  - `mix precommit` passes.
  - No old memory/compaction modules remain in runtime code.
  - No unsafe logging/telemetry/prompt persistence is introduced.
  - Final diff is reviewed for tenant scoping, token secrecy, and retention.
- **Validation**:
  - `mix precommit`
  - `rg` checks for removed module names and unsafe terms.

## Sprint 13: Staging Deployment And AgentMemory Runtime QA

**Goal**: Prove the completed Phase 48 AgentMemory architecture is deployed to
staging, migrated, tenant-safe, and validated through the same durable
widget-turn path used by the current staging tenant.

**Complexity**: Critical/security-sensitive because it touches staging deploys,
tenant data, live provider routing, external e-commerce context, provider quota,
and admin/widget secrecy boundaries. Execute this Sprint as a single batch and
stop after the handoff.

**Demo/Validation**:

- Staging is running the Phase 48 commit or newer.
- Staging migrations include all `agent_memory_*` tables and old chat
  memory/compaction table removals.
- Current staging tenant `ten_g6PuNsp2Cjaz4cpT` and origin
  `http://82.39.186.26:34159` pass readiness checks.
- Dry-run evaluation reports a safe request ceiling before live provider spend.
- A bounded live/manual QA pass validates AgentMemory continuity, context
  assembly, read-only ecommerce behavior, and safe audit surfaces.
- Any runtime failure is triaged as code defect, provider/runtime issue, tenant
  configuration issue, or external quota/capacity issue before closure.

### Task 13.1: Confirm Deploy Candidate And Staging Baseline

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - local git/Kamal staging commands
- **Description**: Record the local Phase 48 commit intended for staging,
  inspect staging health, and determine whether staging is already on that
  commit or requires deployment.
- **Dependencies**: Sprint 12
- **Acceptance Criteria**:
  - Local candidate commit is recorded in the Sprint handoff.
  - Staging `/up` responds before any deploy attempt.
  - `kamal details -d staging` or equivalent confirms the currently deployed
    image/version without exposing secrets.
  - If staging is already current, deployment is skipped and the reason is
    recorded.
- **Validation**:
  - `git log -1 --oneline`
  - `kamal details -d staging`
  - `curl -fsS http://82.39.186.26:34160/up`

### Task 13.2: Deploy And Migrate Phase 48 To Staging If Needed

- **Location**:
  - `config/deploy.staging.yml`
  - staging release/migration commands
- **Description**: Deploy the candidate commit to staging only when Task 13.1
  proves staging is behind. Run migrations and verify AgentMemory schema state.
- **Dependencies**: Task 13.1
- **Acceptance Criteria**:
  - Deploy command succeeds or is explicitly skipped because staging is current.
  - `bin/migrate` succeeds on staging.
  - AgentMemory tables exist in staging Postgres.
  - Old chat memory/compaction tables are absent after the removal migration.
  - No deploy output, logs, or handoff text includes provider keys, widget
    tokens, integration tokens, admin tokens, raw prompts, or customer messages.
- **Validation**:
  - `kamal deploy -d staging`
  - `kamal app exec -d staging -p --reuse "bin/migrate"`
  - Staging one-off safe DB/schema checks for `agent_memory_sessions`,
    `agent_memory_reasoning_attempts`, `agent_memory_context_manifests`, and
    removed old memory tables.
  - `curl -fsS http://82.39.186.26:34160/up`

### Task 13.3: Verify Staging Tenant, RAG, AgentMemory, And Dry-Run Budget

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `lib/chatbot_hub_ve/operations/assistant_evaluation.ex`
  - `priv/assistant_evaluation/corpora/`
- **Description**: Verify the current staging tenant and storefront origin,
  semantic RAG readiness, AgentMemory worker/schema readiness, and corpus
  request budget before any live LLM spend.
- **Dependencies**: Task 13.2
- **Acceptance Criteria**:
  - Tenant `ten_g6PuNsp2Cjaz4cpT` resolves and owns origin
    `http://82.39.186.26:34159`.
  - RAG health is green enough for staging widget QA.
  - AgentMemory queues and recent schema state are inspectable without raw
    transcript/prompt/provider payload leakage.
  - Corpus dry-run output includes expected runner, workflow contract, route
    mode, request ceiling, token budget, and cases without executing provider
    calls.
- **Validation**:
  - Safe `kamal app exec -d staging --reuse` tenant/origin/RAG health checks.
  - Dry-run:
    `ChatbotHubVe.Operations.AssistantEvaluation.dry_run("ten_g6PuNsp2Cjaz4cpT", "http://82.39.186.26:34159", corpus: ["general_store_baseline_v1", "general_store_long_chat_service_v1"], daily_attempt_limit: 30, prompt_budget_mode: "8k", rpm_limit: 5, token_budget: 180_000)`.

### Task 13.4: Execute Bounded AgentMemory Live/Manual QA

- **Location**:
  - Hub admin staging tenant settings
  - Spree staging widget at `http://82.39.186.26:34159`
  - staging assistant evaluation report output
- **Description**: With an explicit QA window and provider budget cap, run a
  bounded staging QA pass through the durable widget-turn path and manually
  exercise AgentMemory follow-up behavior.
- **Dependencies**: Task 13.3
- **Acceptance Criteria**:
  - Live QA is intentionally enabled for the tenant and daily cap is set before
    execution.
  - The run stops on provider auth, quota, timeout, or configuration failure
    instead of retrying blindly.
  - Long-chat and follow-up cases preserve current intent, assistant
    commitments, negative findings, contradictions, and stale-memory handling.
  - Manual widget QA includes the historical plumbing/follow-up pattern, e.g.
    "Todas esas/todas las que mencionaste", and verifies the assistant stays on
    the current plumbing context instead of drifting.
  - Responses remain read-only: no cart, checkout, order mutation, product
    mutation, or support-handoff claims.
  - Admin audit surfaces show safe prompt manifests/context layers and do not
    render raw prompts, raw customer messages, provider payloads, tokens, or
    credentials.
- **Validation**:
  - Execute only after Task 13.3 dry-run:
    `ChatbotHubVe.Operations.AssistantEvaluation.run("ten_g6PuNsp2Cjaz4cpT", "http://82.39.186.26:34159", corpus: ["general_store_baseline_v1", "general_store_long_chat_service_v1"], daily_attempt_limit: 30, prompt_budget_mode: "8k", rpm_limit: 5, token_budget: 180_000)`.
  - One manual storefront widget QA session against the staging tenant.
  - Admin chat-session audit review for the generated session IDs.

### Task 13.5: Triage, Fix, Re-Validate, And Record Closure

- **Location**:
  - failing runtime modules/tests, if any
  - `docs/deployment/staging-runbook.md`
  - `docs/llm-provider-evaluation.md`
- **Description**: If staging QA finds defects, classify and fix code defects in
  narrow patches, then redeploy/re-run the smallest failing check. If failures
  are external provider capacity/quota or tenant configuration, record that
  separately from answer-quality defects.
- **Dependencies**: Task 13.4
- **Acceptance Criteria**:
  - All code defects found by Sprint 13 have focused tests and pass
    `mix precommit`.
  - Staging is revalidated after fixes or the external blocker is explicitly
    documented.
  - Report path(s), generated session IDs, deployed commit, route settings,
    dry-run request ceiling, live attempt count, and failure labels are recorded
    without raw prompts/answers/secrets.
  - Tenant live QA mode is returned to the intended post-QA setting.
- **Validation**:
  - Focused tests for any code fixes.
  - `mix precommit`
  - `mix quality.agent` if code fixes touch AgentMemory, LLM, prompt assembly,
    provider routing, telemetry, logging, or admin audit surfaces.
  - Final staging `/up` check.

## Testing Strategy

- Start with fixture-driven tests before runtime changes.
- Use fake LLM providers for memory derivation, validation, summary, and dream
  jobs by default.
- Add focused tests per Sprint, then run `mix precommit` at the end of each
  Sprint because this plan is security-sensitive.
- Add tenant isolation tests for every `AgentMemory` query and worker.
- Add privacy tests proving unsafe raw messages, prompts, provider payloads,
  tokens, credentials, and authorization headers are not persisted, logged, or
  emitted.
- Add migration tests/reviews for indexes, defaults, rollback behavior, and
  destructive cleanup.
- Add browser QA only if Sprint 11 adds or changes admin LiveView UI.
- Sprint 13 adds staging-specific validation after local quality gates pass. Run
  dry-runs before live provider execution and stop on the first provider auth,
  quota, timeout, or configuration failure.

## Potential Risks & Gotchas

- **Scope explosion**: "Honcho-level" can become too broad. Keep Sprint 1 evals
  and Sprint 4 contracts narrow enough to ship incrementally.
- **Planner coupling**: Existing planner code may assume memory patch fields.
  Sprint 8 must preserve historical audit reading while removing runtime writes.
- **Migration risk**: Dropping old tables is safe only after all runtime paths are
  moved. Sprint 10 must verify with `rg` and focused runtime tests before table
  cleanup.
- **LLM cost/latency**: Memory derivation, validation, summaries, and dream jobs
  must run outside the hot path except emergency budget cases.
- **False semantic validation**: LLM validators can be wrong. Require source
  provenance, confidence, and quarantine paths rather than hard-deleting rejected
  candidates immediately.
- **Prompt budget regression**: Context assembly can become larger than current
  prompts. Sprint 7 must include token accounting and omission manifests.
- **Privacy regression**: Memory jobs may be tempted to store richer context.
  Enforce redacted-only inputs and safe attempt audits from Sprint 3 onward.
- **Testing drift**: Fake-provider tests can overfit schemas. Keep eval fixtures
  as behavioral cases, not only parser tests.
- **Staging drift**: The current staging tenant, route order, provider quota, or
  storefront origin may differ from docs. Sprint 13 must verify those values
  before deployment or live QA.
- **Provider spend**: Live QA can consume paid quota. Sprint 13 must dry-run the
  request ceiling and set explicit daily/token/RPM caps before execution.

## Rollback Plan

- Before Sprint 7, runtime rollback is straightforward: disable memory ingestion
  workers and keep existing prompt/compaction path active.
- During Sprints 7-9, keep a runtime feature flag or config switch that can route
  prompt assembly back to the prior path until Sprint 10 deletes it.
- After Sprint 10 deletes old services and drops old tables, rollback requires
  reverting the Sprint 10 commit and restoring migrations in development/staging.
- Memory derivation, validation, summary, and dream workers should each have
  independent disable switches so failures degrade to recent transcript plus RAG
  rather than breaking chat turns.
- Sprint 13 staging rollback uses `kamal rollback <version> -d staging` or
  `kamal app stop -d staging && kamal deploy -d staging` back to the prior
  known-good image. If widget behavior breaks the storefront, remove or disable
  the staging widget snippet and return the tenant to demo mode.

## Execution Notes

- Execute exactly one Sprint per batch unless the user explicitly revises the
  critical/security classification.
- Commit after each completed Sprint.
- Do not skip ahead to removal Sprints before replacement Sprints pass their
  validation.
- If local code reveals a safer smaller boundary, stop and revise this plan
  before continuing.
- Sprint 13 is an operational staging Sprint. Do not spend live provider quota
  or change tenant live routing until the dry-run budget and QA window are
  explicitly confirmed.
