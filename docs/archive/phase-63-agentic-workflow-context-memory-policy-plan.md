# Plan: Phase 63 Agentic Workflow Context, Memory, And Retrieval Policy Integration

**Generated**: 2026-07-02
**Estimated Complexity**: High / Security-Sensitive Context Policy,
Retrieval Scope Enforcement, Shadow Runtime Contract Hardening
**Status**: Planned
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Overview

Phase 63 is the next Agentic Workflow Builder child plan after the completed
Phase 57 research contract, Phase 58 source-bundle and compiler contract,
Phase 59 persistence/versioning/assignment model, Phase 60 schema-routing
validation, Phase 61 shadow runtime engine, and Phase 62 tool registry and
approval hardening.

This phase should make context assembly, AgentMemory participation, recent
message windows, long-session compaction, RAG retrieval, organization
knowledge scopes, prompt manifests, and workflow state visible as validated
workflow-level policy. The phase should deepen the current shallow
`policies.context` metadata into explicit source-bundle and compiled-workflow
contracts, normalize those policies through backend modules, and carry safe
policy metadata into the Phase 61 shadow runtime and traces.

Phase 63 must not migrate live chat execution to persisted workflow
assignments. The current storefront `planned_tool_answer` runtime remains the
live path until Phase 67 or a later explicit migration phase. This phase
hardens the builder contract and shadow runtime so later admin UX, simulation,
eval gates, rollout gates, and current-runtime migration can reason about
context and retrieval behavior without trusting prompt prose or model output.

Each sprint must be completed, validated, and committed before starting the
next sprint.

## User Decisions Resolved For This Plan

The following decisions were confirmed on 2026-07-02 and are the Phase 63
implementation boundary:

- Phase boundary: **Backend contract, validation, and shadow runtime only**.
  Do not migrate live chat to persisted workflow assignments.
- Output target: **Create this child plan under `docs/archive/`**. The roadmap
  already points to this file, so no roadmap status change is required until
  implementation completes or the implementer decides to add a short status
  note.
- Policy depth: **Deepen `policies.context`** to cover memory read layers,
  memory write mode, recent transcript windows, compaction/session summaries,
  RAG mode, top-k, live facts, retrieval scope, organization knowledge scope,
  prompt visibility, and safe manifest projection.
- Runtime shape: **Dedicated workflow policy modules** under
  `AgenticWorkflows`, compiled into `AgenticWorkflows.Runtime.CompiledWorkflow`.
  The generic graph engine should continue using injected handlers and should
  not directly call RAG, LLM, or AgentMemory.
- AgentMemory writes: **Graph-visible metadata, fail-closed execution**.
  Durable memory writes continue only through existing completed-safe-turn
  `AgentMemory` ingestion, reasoning, validation, and acceptance paths.
- Organization retrieval: **Source bundles may declare policy only**. Runtime
  allowed tenant IDs must come from trusted `Assistants.RuntimeScope` and
  active knowledge scopes, never from artifact-provided tenant IDs.
- Fixtures and examples: **Update canonical safe examples** for
  `planned_tool_answer` with policy refs, counts, hashes, and safe metadata
  only. Do not include prompt bodies or customer message text.
- Tests: **Focused validation and parity tests** for source-bundle policy
  validation, policy normalization, runtime compiler behavior, trace
  projection, shadow adapter parity, tenant/organization retrieval failures,
  and unchanged live chat behavior.
- Dependencies: **No new external dependencies**. Reuse the existing JSON
  Schema validator wrapper, Ecto/domain modules, `AgentMemory`, and `RAG`
  boundaries.
- Sprint shape: **Four sprints**: contract/schema updates, policy
  normalization/validation, runtime/shadow integration, and fixtures/tests/docs
  hardening.

## Why Phase 63 Is Next

`docs/plans/agentic-workflow-builder-roadmap.md` marks Phase 62 as complete as
backend and shadow-runtime tool authorization hardening, with live chat still
not migrated to persisted workflow assignments. The roadmap then lists Phase
63 as context, memory, and retrieval policy integration.

Phase 63 is now the right next phase because:

- Phase 58 introduced operation types such as `assemble_context`,
  `select_agent_memory`, and `retrieve_context`, plus shallow policy metadata
  for context, retrieval scope, AgentMemory visibility, and safe prompt
  visibility.
- Phase 59 added the `context_memory_policy` safe JSONB field to immutable
  workflow versions, so Phase 63 does not need new persistence tables for the
  first pass.
- Phase 60 validates schemas, edge predicates, and context mappings, but it
  does not validate deep context, memory, retrieval, or knowledge-scope policy.
- Phase 61 compiles and executes shadow workflow contracts, but
  `CompiledWorkflow` does not yet carry first-class context policy metadata,
  and the engine does not project context-policy decisions into trace metadata.
- Phase 62 validates and authorizes tool grants, but tool access is not yet
  intersected with graph-visible retrieval and context policy.
- Later phases need this boundary before admin builder UX, simulation, trace
  replay, eval gates, rollout gates, and current-runtime migration can safely
  display, simulate, compare, or activate workflow versions.

## Phase 57 To Phase 62 Context To Preserve

Settled architecture decisions:

- `Agent` means one LLM attempt definition.
- Agent type remains limited to `text`, `json`, and `tools`.
- Names such as `planner`, `tool_orchestrator`, `final_answer`, `router`, and
  `evidence_reviewer` are workflow-authored identifiers, not platform roles.
- Backend operations such as context assembly, memory selection, retrieval,
  tool execution, validation, audit projection, retry, fallback, approval,
  budget guards, and safe state projection are not agents.
- A `tools` agent may produce provider-native tool calls or tool-selection
  intent, but actual tool execution remains backend-owned.
- Model output must never authorize tools, data access, tenant scope,
  organization scope, retrieval scope expansion, side effects, memory writes,
  approvals, or privileged actions.
- Mermaid plus sidecar JSON is the editable source bundle.
- Sidecar JSON is authoritative for execution metadata.
- Mermaid is human-readable topology and safe audit context.
- Compiled workflow JSON is the backend execution artifact.
- Runtime audit must reference immutable workflow versions, never mutable
  workflow rows.
- Workflow versions may be persisted as `pending`, `valid`, or `invalid`, but
  execution and activation must require `valid`.
- Prompt-body editing is out of MVP scope.
- Prompt bodies, raw customer messages, raw provider payloads, raw tool
  payloads, credentials, tokens, token digests, authorization headers, hidden
  reasoning, and unrestricted transcript content must not be stored in runtime
  state, trace metadata, validation reports, workflow artifacts, tests,
  fixtures, logs, LiveView assigns, browser payloads, or admin previews.

Current canonical source-bundle fixture:

- Mermaid source:
  `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- Sidecar JSON:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- Compiled example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- Validation report example:
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

## Current Project Context

Existing builder context:

- `AgenticAssistantPlatformVe.AgenticWorkflows` owns workflow definitions,
  immutable workflow versions, validation, activation, active assignment
  resolution, and rollback.
- `AgenticWorkflows.validate_and_create_version/3` validates source-bundle
  artifacts before creating valid or invalid workflow-version snapshots.
- `AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion` already has a
  safe JSONB field for `context_memory_policy`.
- `AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety` rejects unsafe
  prompt, message, provider, tool, credential, token, authorization, and hidden
  reasoning payloads before persistence.
- `AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator` validates
  metadata only. Its boundary explicitly does not execute workflow nodes,
  invoke LLM providers, run tools, authorize data access, or assemble prompts.
- `AgenticAssistantPlatformVe.AgenticWorkflows.ContextMapping` validates safe
  producer-to-consumer mappings, but it does not own runtime retrieval or
  memory selection policy.
- `AgenticAssistantPlatformVe.AgenticWorkflows.ValidationReport` already emits
  safe validation reports for admin UI and API clients.
- `docs/schemas/agentic-workflow-builder/sidecar.schema.json` currently has a
  shallow `context_policy` object with `agent_memory`, `retrieval_scope`,
  `organization_scope`, and `prompt_content_visibility`.
- `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
  carries nodes, tool grants, schemas, context mappings, and audit projection,
  but does not yet expose a first-class normalized context policy contract.

Existing AgentMemory context:

- `AgenticAssistantPlatformVe.AgentMemory.ContextAssembler` selects
  phase-appropriate memory layers, recall fragments, extra context, and recent
  transcript within token budgets.
- `AgenticAssistantPlatformVe.AgentMemory.ContextBudget` owns per-phase target
  and hard cap behavior.
- `AgenticAssistantPlatformVe.AgentMemory.ContextLayer` redacts layer content
  and scrubs unsafe source metadata.
- `AgenticAssistantPlatformVe.AgentMemory.ContextManifest` persists safe
  context metadata such as layer entries, token estimates, source counts,
  omissions, privacy class, retention policy, and hashes.
- `AgenticAssistantPlatformVe.AgentMemory.QueryPlan` records safe selection
  classifications and hashes only. Raw user text is used transiently for local
  hashes and is not stored in the plan or manifest.
- `AgentMemory` owns memory products derived from completed safe turns, not
  planner output. Planner annotations are non-persistent unless they pass
  through the existing memory event, reasoning, validation, and acceptance
  paths.

Existing RAG and retrieval context:

- `AgenticAssistantPlatformVe.RAG` accepts trusted `Tenants.Scope` and
  `Assistants.RuntimeScope` values for retrieval and grounding.
- `AgenticAssistantPlatformVe.RAG.RetrievalScope` derives allowed tenant IDs
  from tenant scopes or organization assistant runtime scopes.
- `AgenticAssistantPlatformVe.RAG.Query` redacts query text, hashes the
  redacted query, clamps `top_k`, and stores safe retrieval-scope metadata.
- `AgenticAssistantPlatformVe.RAG.Retriever` filters tenant and organization
  retrieval by allowed tenant IDs at the query layer.
- Organization retrieval intentionally skips embeddings today and uses scoped
  lexical/hybrid-safe behavior where supported.
- `AgenticAssistantPlatformVe.RAG.Traces` persists safe retrieval traces with
  query hashes, bounded redacted query text, retrieval mode, top-k, result
  count, live-facts status, safe items, and safe metadata only.
- `docs/organization-tenant-model.md` defines knowledge scope as an explicit
  allowlist of tenant catalogs an assistant may search. It is a security
  boundary, not only a retrieval setting.

Existing runtime context:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler` compiles
  validated `compiled_workflow_json` into runtime structs and rejects unsafe
  artifacts, unsupported node kinds, invalid schema refs, invalid predicates,
  invalid tool grants, missing hard limits, example artifacts, and unsafe audit
  projections.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow` stores
  workflow key, compiler/source metadata, nodes, edges, schema definitions,
  tool grants, context mappings, and audit projection. It does not yet store
  normalized context, memory, or retrieval policies.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Engine` is a pure graph
  walker with injected handlers. It should remain decoupled from direct
  AgentMemory, RAG, LLM, and tool execution calls.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.State` stores
  server-owned safe workflow state, node outputs, validation status, tool calls,
  counters, hard limits, terminal status, and safe metadata.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace` allowlists safe
  trace metadata. It should be extended for context policy decisions without
  allowing raw context, prompt, query, transcript, provider payload, or tool
  payload content.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter`
  proves deterministic shadow parity for the current graph shape. Phase 63
  should extend this adapter only enough to prove policy metadata flow and
  fail-closed behavior without replacing live chat.

Existing tests:

- Builder validation and persistence tests live under
  `test/agentic_assistant_platform_ve/agentic_workflows/`.
- Runtime compiler and shadow engine tests live under
  `test/agentic_assistant_platform_ve/agentic_workflows/runtime/`.
- AgentMemory tests live under
  `test/agentic_assistant_platform_ve/agent_memory/`.
- RAG tests live under `test/agentic_assistant_platform_ve/rag/`.
- Current live chat runtime characterization tests live under
  `test/agentic_assistant_platform_ve/chat/runtime/`.

## Accepted Design Decisions For Phase 63

- Add policy normalization under the `AgenticWorkflows` bounded context because
  context, memory, and retrieval policies are workflow-version contracts.
- Keep actual AgentMemory selection and RAG retrieval behavior in existing
  `AgentMemory` and `RAG` modules. Phase 63 validates and compiles policy; it
  does not create a replacement context assembler or retriever.
- Keep the generic workflow engine pure. It may carry context-policy metadata
  and trace policy decisions, but node effects remain injected through
  handlers.
- Store normalized safe policy summaries inside immutable workflow-version
  artifacts and compiled runtime structs. Do not add database tables unless
  implementation discovers a hard need.
- Use policy refs and safe bounded metadata in source bundles and compiled
  examples. Do not store raw prompt bodies, raw messages, raw provider payloads,
  raw tool payloads, credentials, tokens, token digests, authorization headers,
  hidden reasoning, or unrestricted transcript text.
- Treat workflow-level context policy as the hard ceiling. Future agent-level
  overrides can only narrow behavior inside the workflow-level caps.
- Support graph-visible memory write policy metadata, but keep executable
  graph behavior read-only or fail-closed for memory writes in Phase 63.
- Keep durable memory writes on existing completed-safe-turn ingestion,
  reasoning, validation, and acceptance paths.
- Retrieval scope must be derived from trusted server runtime scope. Source
  bundles may declare `owner_derived` or `explicit_knowledge_scope_only`, but
  may not include tenant database IDs, tenant public IDs to search, raw lists
  of allowed tenants, or any value that expands authorization.
- Tool grants and retrieval policy must intersect safely. A read-only catalog
  tool grant does not bypass tenant or organization retrieval scope.
- Prompt manifests and context manifests may store safe layer names, refs,
  versions, hashes, source ranges, token estimates, omitted-layer reasons,
  status labels, and bounded counts. They must not become prompt or transcript
  viewers.
- Do not add admin LiveViews, browser routes, public APIs, widget changes,
  upload packaging, simulation UI, eval gates, rollout gates, production seed,
  canary controls, or kill switches in Phase 63.
- Do not add new external dependencies.

## Prerequisites

Read and preserve:

- `AGENTS.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- `docs/agentic-workflow-schema-routing-contract.md`
- `docs/agentic-workflow-tool-registry-approvals-contract.md`
- `docs/architecture.md`
- `docs/security.md`
- `docs/organization-tenant-model.md`
- `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
- `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`
- `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiled_workflow.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/trace.ex`
- `lib/agentic_assistant_platform_ve/agent_memory/context_assembler.ex`
- `lib/agentic_assistant_platform_ve/agent_memory/context_budget.ex`
- `lib/agentic_assistant_platform_ve/agent_memory/context_layer.ex`
- `lib/agentic_assistant_platform_ve/agent_memory/context_manifest.ex`
- `lib/agentic_assistant_platform_ve/agent_memory/query_plan.ex`
- `lib/agentic_assistant_platform_ve/rag.ex`
- `lib/agentic_assistant_platform_ve/rag/retrieval_scope.ex`
- `lib/agentic_assistant_platform_ve/rag/query.ex`
- `lib/agentic_assistant_platform_ve/rag/retriever.ex`
- `lib/agentic_assistant_platform_ve/rag/traces.ex`
- `lib/agentic_assistant_platform_ve/assistants/runtime_scope.ex`

No external documentation lookup should be required unless implementation
touches version-sensitive framework APIs or changes the JSON Schema validator
usage. Phase 63 should reuse existing dependencies.

## Sprint 1: Contract And Schema Policy Shape

**Goal**: Define the Phase 63 context, memory, and retrieval policy contract in
docs, source-bundle schemas, compiled-workflow schemas, and canonical safe
fixtures.

**Commit**: `docs: define phase 63 context policy contract`

**Demo/Validation**:

- The canonical sidecar fixture visibly declares context, memory, retrieval,
  organization-scope, prompt-manifest, and safe projection policy.
- JSON schemas reject artifact-provided tenant scope expansion and prompt
  content visibility other than `metadata_only`.
- All examples remain safe metadata only.

### Task 1.1: Add The Phase 63 Contract Document

- **Location**:
  - `docs/agentic-workflow-context-memory-retrieval-policy-contract.md`
- **Description**: Create a contract document that defines the Phase 63 policy
  vocabulary and execution boundaries:
  - workflow-level context policy
  - memory read policy
  - memory write policy
  - recent transcript window policy
  - compaction/session-summary policy
  - retrieval policy
  - organization knowledge-scope policy
  - live-facts policy
  - prompt/context manifest projection policy
  - workflow-state projection policy
  - trace metadata policy
- **Dependencies**: None.
- **Acceptance Criteria**:
  - The document states Phase 63 does not migrate live chat execution.
  - The document states source bundles cannot authorize tenant or organization
    retrieval scope expansion.
  - The document defines all policy fields as safe metadata, refs, enums,
    hashes, counts, or bounded limits.
  - The document explicitly forbids raw prompts, raw messages, raw provider
    payloads, raw tool payloads, credentials, tokens, token digests,
    authorization headers, hidden reasoning, and unrestricted transcript text.
- **Validation**:
  - Proofread the document.
  - Run `mix format --check-formatted` only if code was also touched in the
    same sprint.
  - Run `git diff --check`.

### Task 1.2: Update Source-Bundle JSON Schema Context Policy

- **Location**:
  - `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- **Description**: Replace or extend the shallow `context_policy` object with a
  backward-compatible Phase 63 shape that validates:
  - `id`
  - `agent_memory.mode`
  - `agent_memory.read_layers`
  - `agent_memory.write_mode`
  - `recent_messages.window`
  - `compaction.mode`
  - `retrieval.scope`
  - `retrieval.mode`
  - `retrieval.top_k`
  - `retrieval.live_facts`
  - `organization_scope.mode`
  - `prompt_content_visibility`
  - `manifest_projection`
  - `workflow_state_projection`
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - `prompt_content_visibility` accepts only `metadata_only`.
  - `agent_memory.write_mode` can be declared, but executable values are
    constrained to fail-closed metadata in Phase 63.
  - Retrieval scope enums allow policy names such as `owner_derived` and
    `explicit_knowledge_scope_only`, but do not allow raw tenant IDs, raw
    tenant public IDs, or owner-provided tenant lists.
  - `top_k` is bounded to match or narrow the existing RAG cap.
  - Unknown policy fields either fail closed or are explicitly routed to safe
    metadata extension points with bounded shapes.
- **Validation**:
  - Run the schema-focused tests once Sprint 2 adds validators.
  - Run `git diff --check`.

### Task 1.3: Update Compiled Workflow Schema Policy Shape

- **Location**:
  - `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- **Description**: Add normalized compiled-policy sections that a runtime
  compiler can consume without reading sidecar JSON:
  - `context_policy`
  - `memory_policy`
  - `retrieval_policy`
  - `manifest_projection_policy`
  - or a single normalized `policies.context` shape if that better fits the
    current schema.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Compiled policy contains no raw context content or prompt body.
  - Compiled policy contains only refs, bounded limits, enums, safe hashes,
    booleans, counts, and safe projection names.
  - Runtime artifacts remain independently executable from compiled JSON only.
  - Example artifacts still marked `example` and `not_runtime_artifact` remain
    rejected by runtime compiler unless copied and normalized by tests.
- **Validation**:
  - Run schema fixture validation once Sprint 2 adds validators.
  - Run `git diff --check`.

### Task 1.4: Extend Validation Report Schema Codes

- **Location**:
  - `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/validation_report.ex`
    if the implementation keeps issue code allowlists in Elixir
- **Description**: Add stable safe issue codes for context, memory, and
  retrieval policy failures.
- **Dependencies**: Tasks 1.1-1.3.
- **Acceptance Criteria**:
  - Add codes for at least:
    - `invalid_context_policy`
    - `unsafe_context_policy`
    - `invalid_memory_read_policy`
    - `memory_write_not_executable`
    - `invalid_recent_messages_policy`
    - `invalid_compaction_policy`
    - `invalid_retrieval_policy`
    - `retrieval_scope_expansion_forbidden`
    - `invalid_organization_scope_policy`
    - `unsafe_manifest_projection`
    - `context_policy_ref_not_found`
  - Messages remain bounded and public-safe.
  - Validation reports do not include raw prompts, messages, query text beyond
    existing bounded redaction rules, provider payloads, tool payloads, tokens,
    credentials, or hidden reasoning.
- **Validation**:
  - Update or add report schema tests in Sprint 2.
  - Run `git diff --check`.

### Task 1.5: Update Canonical Source-Bundle Fixtures

- **Location**:
  - `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`
- **Description**: Update the canonical current workflow examples to show the
  new policy contract:
  - a graph-visible `assemble_context` policy node
  - safe memory read policy examples
  - fail-closed memory write policy example
  - tenant storefront retrieval policy
  - organization knowledge-scope policy example as non-executable metadata
  - safe manifest projection metadata
- **Dependencies**: Tasks 1.1-1.4.
- **Acceptance Criteria**:
  - Mermaid labels visibly mirror safe policy refs and major limits.
  - Sidecar and compiled examples contain safe refs, limits, enums, hashes, and
    projection names only.
  - Organization example does not include tenant IDs or tenant public IDs to
    search.
  - The validation report example includes safe issue/result examples for the
    new policy surface.
- **Validation**:
  - Run `git diff --check`.
  - Run focused schema/fixture tests after Sprint 2.

## Sprint 2: Policy Normalization And Source-Bundle Validation

**Goal**: Add backend policy modules that normalize and validate context,
memory, retrieval, and manifest projection policy before workflow versions can
be marked valid.

**Commit**: `feat: validate agentic workflow context policies`

**Demo/Validation**:

- `SourceBundleValidator` rejects unsafe context policy, artifact-provided
  tenant expansion, unsupported memory writes, unsafe manifest projection, and
  invalid retrieval limits.
- Valid Phase 63 canonical fixtures produce safe policy summaries that can be
  persisted on workflow versions.

### Task 2.1: Add Context Policy Normalization Module

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/context_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/context_policy_test.exs`
- **Description**: Add a focused module that normalizes workflow context policy
  from sidecar and compiled metadata into safe maps or structs.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Normalization accepts the canonical Phase 63 fixture shape.
  - Unknown or unsafe values fail closed with safe issue structs/maps.
  - The normalized policy contains only safe refs, enums, bounded integers,
    booleans, hashes, and projection names.
  - `ArtifactSafety.safe?/1` remains true for normalized policies.
  - The module does not call RAG, AgentMemory, LLM providers, tools, Repo, or
    external services.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/context_policy_test.exs`

### Task 2.2: Add Memory Policy Normalization

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/memory_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/memory_policy_test.exs`
- **Description**: Normalize AgentMemory read/write policy:
  - supported phase names
  - allowed read layers
  - layer budgets and required flags
  - recent transcript window refs
  - compaction/session-summary mode
  - write mode metadata
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Read layers align with existing AgentMemory concepts such as summaries,
    current state, peer cards, commitments, relevant conclusions,
    contradictions, negative findings, stale markers, and recent transcript.
  - Durable memory write policy is metadata only in Phase 63. Any executable
    memory write mode yields a safe `memory_write_not_executable` issue.
  - Planner-authored memory writes are rejected or downgraded to fail-closed
    metadata.
  - No raw prompt, message, transcript, provider payload, tool payload,
    credential, token, or hidden reasoning fields can survive normalization.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/memory_policy_test.exs`

### Task 2.3: Add Retrieval Policy Normalization

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/retrieval_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/retrieval_policy_test.exs`
- **Description**: Normalize retrieval policy around existing RAG behavior:
  - retrieval scope declaration
  - tenant vs organization mode
  - top-k bounds
  - retrieval mode
  - embeddings/live-facts flags
  - cache/trace metadata expectations
  - organization knowledge-scope mode
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Policy can only declare `owner_derived` or
    `explicit_knowledge_scope_only` style behavior; it cannot provide allowed
    tenant IDs.
  - Organization policy requires active knowledge-scope derivation at runtime.
  - Tenant storefront policy resolves to the tenant's own runtime scope.
  - Top-k is bounded to the existing `RAG.Query` cap or a narrower contract.
  - Policy intersects with tool grants by declaring that tools cannot bypass
    retrieval scope.
  - Unsafe artifact fields are rejected with
    `retrieval_scope_expansion_forbidden` or `unsafe_context_policy`.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/retrieval_policy_test.exs`

### Task 2.4: Add Manifest Projection Policy Normalization

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/manifest_projection_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/manifest_projection_policy_test.exs`
- **Description**: Normalize safe prompt/context/retrieval manifest projection
  policy for runtime and admin display.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Allowed projections include safe layer names, source ranges, refs, hashes,
    token estimates, omitted-layer reasons, retrieval trace public IDs,
    retrieval mode, top-k, result count, live-facts status, and bounded status
    labels.
  - Projection policy rejects prompt bodies, raw messages, raw transcripts,
    raw queries, provider bodies, tool args/results, credentials, tokens,
    token digests, authorization headers, and hidden reasoning.
  - Projection policy is reusable by runtime trace tests in Sprint 3.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/manifest_projection_policy_test.exs`

### Task 2.5: Wire Policies Into SourceBundleValidator

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- **Description**: Validate context, memory, retrieval, and manifest projection
  policy alongside existing schema, tool grant, edge predicate, and context
  mapping validation.
- **Dependencies**: Tasks 2.1-2.4.
- **Acceptance Criteria**:
  - Valid canonical Phase 63 fixture returns safe policy summaries in
    `validate_result/2`, including `context_memory_policy` or equivalent.
  - Invalid policy returns safe validation report issues with stable codes and
    JSON Pointer paths.
  - Validation fails closed for:
    - raw prompt/message fields
    - artifact-provided tenant IDs or allowed tenant lists
    - non-`metadata_only` prompt content visibility
    - executable memory writes
    - top-k above contract cap
    - unknown retrieval scope expansion
    - unsafe manifest projection fields
  - Existing Phase 60 and Phase 62 validation tests continue passing.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/context_policy_test.exs test/agentic_assistant_platform_ve/agentic_workflows/memory_policy_test.exs test/agentic_assistant_platform_ve/agentic_workflows/retrieval_policy_test.exs test/agentic_assistant_platform_ve/agentic_workflows/manifest_projection_policy_test.exs`

### Task 2.6: Persist Safe Policy Summaries On Workflow Versions

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_version.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- **Description**: Ensure valid workflow-version creation stores normalized
  safe context/memory/retrieval policy summaries in the existing
  `context_memory_policy` field.
- **Dependencies**: Task 2.5.
- **Acceptance Criteria**:
  - No migration is required unless implementation discovers a hard field-size
    or constraint need.
  - Existing invalid review snapshot behavior remains intact.
  - Unsafe policy summaries are rejected before persistence.
  - Persisted summaries do not contain raw prompts, messages, provider
    payloads, tool payloads, credentials, tokens, token digests, authorization
    headers, hidden reasoning, or unrestricted transcript text.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`

## Sprint 3: Runtime Compiler, Shadow Policy Flow, And Trace Projection

**Goal**: Compile normalized context policies into the runtime contract and
prove shadow runtime policy metadata flow without changing live chat behavior.

**Commit**: `feat: compile context policies into shadow workflow runtime`

**Demo/Validation**:

- Runtime compiler exposes normalized context/memory/retrieval policy metadata
  on `CompiledWorkflow`.
- Shadow adapter proves policy metadata flow and fail-closed conditions.
- Runtime traces include safe policy decisions without raw context or payloads.

### Task 3.1: Extend CompiledWorkflow For Context Policies

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiled_workflow.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`
- **Description**: Compile normalized policy metadata from compiled JSON into
  `CompiledWorkflow`.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - `CompiledWorkflow` stores safe `context_policy`, `memory_policy`,
    `retrieval_policy`, and `manifest_projection_policy`, or an equivalent
    normalized aggregate.
  - Runtime compiler rejects missing or unsafe policy refs for nodes that need
    context assembly or retrieval.
  - Runtime compiler rejects compiled artifacts that attempt memory writes in
    executable graph behavior.
  - Runtime compiler still rejects example-only artifacts and unsafe artifacts.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`

### Task 3.2: Extend Runtime State And Trace Safe Metadata

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/state.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/trace.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/state_condition_trace_test.exs`
- **Description**: Add safe trace allowlist keys and optional state metadata
  for context-policy decisions.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Trace may include safe keys such as:
    - `context_policy_ref`
    - `memory_policy_ref`
    - `retrieval_policy_ref`
    - `manifest_projection_ref`
    - `memory_read_mode`
    - `memory_write_mode`
    - `memory_write_executable`
    - `selected_memory_layers`
    - `omitted_memory_layer_reasons`
    - `recent_messages_policy`
    - `compaction_policy`
    - `retrieval_scope_mode`
    - `retrieval_mode`
    - `retrieval_top_k`
    - `organization_scope_mode`
    - `allowed_tenant_count`
    - `prompt_content_visibility`
  - Trace bounds strings, lists, and maps consistently.
  - Trace rejects raw context, prompts, messages, query text, provider
    payloads, tool payloads, credentials, tokens, authorization headers, and
    hidden reasoning.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/state_condition_trace_test.exs`

### Task 3.3: Add Shadow Context Policy Handler Behavior

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_adapter.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
- **Description**: Extend the deterministic shadow adapter so its
  `assemble_context` node records and returns safe context-policy metadata from
  the compiled workflow.
- **Dependencies**: Tasks 3.1-3.2.
- **Acceptance Criteria**:
  - Shadow `assemble_context` succeeds when the compiled policy is valid and
    metadata-only.
  - Shadow `assemble_context` fails closed for executable memory writes,
    invalid retrieval scope expansion, or unsafe manifest projection.
  - Shadow adapter does not call the live `AgentMemory.ContextAssembler` or
    `RAG.Retriever` directly in Phase 63.
  - Existing fake-provider parity paths remain stable.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`

### Task 3.4: Intersect Tool Grants With Retrieval Policy In Shadow Runtime

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_adapter.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
- **Description**: Ensure Phase 62 read-only tool authorization cannot bypass
  Phase 63 retrieval and organization-scope policy in shadow runtime metadata.
- **Dependencies**: Tasks 3.1-3.3.
- **Acceptance Criteria**:
  - Read-only catalog grants remain executable only when retrieval policy is
    valid for the runtime scope.
  - Tool authorization metadata can include safe retrieval-policy refs and
    blocked reasons.
  - The authorizer does not accept tenant IDs or retrieval expansion from model
    output or source-bundle tool call arguments.
  - Existing Phase 62 authorizer tests continue passing.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`

### Task 3.5: Add Runtime Loader Policy Metadata Checks

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/loader.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/loader_test.exs`
- **Description**: Ensure assignment-based shadow runtime loading compiles only
  valid versions with safe context policy metadata.
- **Dependencies**: Tasks 3.1-3.4.
- **Acceptance Criteria**:
  - Loader keeps tenant and organization owner checks centralized through
    `AgenticWorkflows.resolve_active_version/4`.
  - Loader rejects active versions whose compiled policy is missing, unsafe, or
    marked example-only.
  - Loader does not resolve retrieval tenants from artifact metadata.
  - Organization loader tests cover empty or inactive knowledge scope where
    existing fixtures permit it.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/loader_test.exs`

### Task 3.6: Prove Live Chat Runtime Remains Unchanged

- **Location**:
  - `test/agentic_assistant_platform_ve/chat/runtime/*`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
- **Description**: Add or update characterization assertions proving Phase 63
  does not route live chat through persisted workflow assignments.
- **Dependencies**: Tasks 3.1-3.5.
- **Acceptance Criteria**:
  - Current static `planned_tool_answer` chat path remains default.
  - Existing prompt manifests, context manifests, RAG traces, and workflow step
    behavior are not replaced by the shadow runtime.
  - No browser/widget/API contracts change.
- **Validation**:
  - Run the narrow relevant chat runtime tests identified during
    implementation, for example:
    `mix test test/agentic_assistant_platform_ve/chat/runtime`
  - Run the Phase 63 runtime tests from Tasks 3.1-3.5.

## Sprint 4: Policy Fixtures, Cross-Scope Tests, Docs, And Review Gate

**Goal**: Complete canonical fixture validation, tenant/organization failure
coverage, documentation updates, and release-quality verification for Phase 63.

**Commit**: `test: harden agentic workflow context policy coverage`

**Demo/Validation**:

- Canonical fixtures validate and compile through the Phase 63 policy path.
- Tenant and organization retrieval-scope boundaries are covered by tests.
- Docs clearly hand off Phase 64, Phase 65, Phase 66, and Phase 67 work.

### Task 4.1: Add Tenant Storefront Policy Fixture Tests

- **Location**:
  - `test/agentic_assistant_platform_ve/agentic_workflows/context_policy_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`
- **Description**: Validate the canonical tenant storefront policy path from
  source bundle through compiled runtime metadata.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Canonical `planned_tool_answer` sidecar validates.
  - Canonical compiled example can be copied/normalized in tests into a
    runtime-safe artifact and compiled.
  - Safe policy summaries match expected memory/retrieval/manifest refs and
    limits.
  - Fixture tests assert absence of unsafe fields.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/context_policy_test.exs test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`

### Task 4.2: Add Organization Knowledge-Scope Policy Tests

- **Location**:
  - `test/agentic_assistant_platform_ve/agentic_workflows/retrieval_policy_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/loader_test.exs`
  - `test/agentic_assistant_platform_ve/rag/query_test.exs`
  - `test/agentic_assistant_platform_ve/rag/retriever_test.exs` if existing
    fixtures make this narrow enough
- **Description**: Cover organization policy behavior and prove source bundles
  cannot authorize global tenant search.
- **Dependencies**: Sprints 2-3.
- **Acceptance Criteria**:
  - Organization workflow policy declares `explicit_knowledge_scope_only`.
  - Runtime allowed tenant count is derived from `Assistants.RuntimeScope`.
  - Empty, inactive, or missing knowledge scopes fail closed or produce empty
    retrieval according to existing RAG behavior.
  - Artifact-provided tenant IDs, tenant public IDs, or allowed tenant lists are
    rejected.
  - RAG query/retriever tests continue enforcing allowed tenant IDs at query
    boundaries.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/retrieval_policy_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/loader_test.exs`
  - Focused RAG tests if touched:
    `mix test test/agentic_assistant_platform_ve/rag/query_test.exs test/agentic_assistant_platform_ve/rag/retriever_test.exs`

### Task 4.3: Add Unsafe Artifact Regression Tests

- **Location**:
  - `test/agentic_assistant_platform_ve/agentic_workflows/artifact_safety_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/context_policy_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- **Description**: Add targeted regression cases for unsafe context-policy
  payloads.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Tests reject raw prompt fields, raw message fields, raw transcript fields,
    provider request/response fields, tool args/results, credential fields,
    token fields, authorization header fields, hidden reasoning fields, and
    artifact-provided retrieval scope expansion.
  - Rejection emits safe issue codes and bounded messages.
  - No test fixture introduces real secrets or customer data.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/artifact_safety_test.exs test/agentic_assistant_platform_ve/agentic_workflows/context_policy_test.exs test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`

### Task 4.4: Update Architecture And Security Docs

- **Location**:
  - `docs/architecture.md`
  - `docs/security.md`
  - `docs/organization-tenant-model.md`
  - `docs/agentic-workflow-context-memory-retrieval-policy-contract.md`
- **Description**: Document Phase 63 behavior and handoff boundaries.
- **Dependencies**: Sprints 1-3.
- **Acceptance Criteria**:
  - Architecture docs explain graph-visible context policy without claiming
    live chat migration.
  - Security docs state that workflow artifacts cannot authorize retrieval
    scope expansion or durable memory writes.
  - Organization docs reinforce that knowledge scope is the only allowed
    organization retrieval expansion path.
  - Docs name the safe metadata fields available for admin builder and
    simulation phases.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`

### Task 4.5: Update Roadmap Completion Notes After Implementation

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: After Phase 63 implementation is complete and validated,
  update the roadmap section from planned to complete with a concise completed
  output list and still-deferred list.
- **Dependencies**: All Phase 63 implementation tasks.
- **Acceptance Criteria**:
  - Roadmap links to this plan.
  - Roadmap lists completed contract, schema, policy modules, runtime compiler,
    shadow adapter, trace, fixtures, and tests.
  - Roadmap keeps live chat migration, admin builder UX, simulation, eval
    gates, rollout gates, production bootstrap, and current-runtime migration
    deferred.
- **Validation**:
  - Proofread changed roadmap.
  - `git diff --check`

### Task 4.6: Run Focused Phase 63 Validation Suite

- **Location**:
  - Tests under `test/agentic_assistant_platform_ve/agentic_workflows/`
  - Touched AgentMemory, RAG, and chat runtime tests
- **Description**: Run the focused tests proving Phase 63 behavior.
- **Dependencies**: Tasks 4.1-4.5.
- **Acceptance Criteria**:
  - All focused Phase 63 tests pass.
  - Existing Phase 60 schema/routing tests pass.
  - Existing Phase 62 tool authorization tests pass.
  - Existing live chat characterization tests touched by this phase pass.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agent_memory/context_assembler_test.exs test/agentic_assistant_platform_ve/agent_memory/context_layer_test.exs test/agentic_assistant_platform_ve/agent_memory/query_plan_test.exs`
  - `mix test test/agentic_assistant_platform_ve/rag/query_test.exs test/agentic_assistant_platform_ve/rag/traces_test.exs`
  - Relevant `test/agentic_assistant_platform_ve/chat/runtime` tests if live
    runtime code or characterization assertions were touched.

### Task 4.7: Run Project Quality Gate

- **Location**:
  - Whole repository
- **Description**: Run the project quality gate after focused tests pass.
- **Dependencies**: Task 4.6.
- **Acceptance Criteria**:
  - `mix precommit` passes.
  - If `mix precommit` cannot run in the environment, record the exact failure
    and the focused checks that did run.
- **Validation**:
  - `mix precommit`

## Testing Strategy

Use the narrowest meaningful tests while developing, then run the full project
quality gate at the end.

Focused tests by area:

- Policy normalization:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/context_policy_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/memory_policy_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/retrieval_policy_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/manifest_projection_policy_test.exs`
- Source-bundle validation and persistence:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- Runtime compiler and shadow runtime:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/state_condition_trace_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/loader_test.exs`
- Tool intersection:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer_test.exs`
- AgentMemory and RAG adjacency when touched:
  - `mix test test/agentic_assistant_platform_ve/agent_memory/context_assembler_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agent_memory/context_layer_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agent_memory/query_plan_test.exs`
  - `mix test test/agentic_assistant_platform_ve/rag/query_test.exs`
  - `mix test test/agentic_assistant_platform_ve/rag/traces_test.exs`
  - `mix test test/agentic_assistant_platform_ve/rag/retriever_test.exs`
- Live chat preservation:
  - Run relevant `test/agentic_assistant_platform_ve/chat/runtime` tests if any
    chat runtime file or characterization assertion is touched.
- Final gate:
  - `mix precommit`

Browser QA is not required for Phase 63 unless implementation unexpectedly
touches LiveView, templates, JavaScript, CSS, browser routes, widget code, or
admin UI. Those changes should normally be deferred to Phase 64.

## Potential Risks And Gotchas

- **Policy becomes too permissive**: If policy schemas allow arbitrary maps,
  unsafe prompt/message/provider/tool payloads can leak into artifacts or
  traces. Mitigation: prefer explicit fields, bounded extension points, and
  `ArtifactSafety.safe?/1` checks on normalized output.
- **Source bundles accidentally authorize retrieval**: Authoring metadata must
  describe policy only. Mitigation: reject tenant IDs, tenant public IDs,
  allowed tenant lists, and owner-supplied organization scope expansion inside
  source-bundle and compiled artifacts.
- **Memory write semantics become executable too early**: Graph-visible memory
  write metadata could be mistaken for runtime authority. Mitigation: Phase 63
  marks durable writes as non-executable and keeps writes on existing
  completed-safe-turn AgentMemory paths.
- **Runtime compiler drifts from source validation**: If compiler and
  `SourceBundleValidator` validate different policy shapes, invalid artifacts
  may reach runtime. Mitigation: share policy normalization modules between
  source validation and compiler where possible.
- **Trace metadata leaks too much**: Context and retrieval traces are useful,
  but unsafe if they include raw layer content or raw query/message data.
  Mitigation: add explicit trace allowlist keys and bounded values; test common
  sensitive key names.
- **Tool grants bypass retrieval scope**: Phase 62 read-only grants must remain
  subordinate to retrieval policy. Mitigation: include retrieval-policy refs and
  scope status in tool authorization metadata and block invalid policy states.
- **Fixture examples look executable**: Canonical docs may include future
  organization examples. Mitigation: mark non-executable examples clearly and
  make runtime compiler reject examples unless tests copy/normalize them.
- **Live chat behavior changes unintentionally**: Phase 63 is preparatory.
  Mitigation: keep generic runtime shadow-only and run live chat
  characterization tests when adjacent files are touched.
- **Over-modeling creates a second context assembler**: Phase 63 should not
  duplicate AgentMemory or RAG internals. Mitigation: policy modules normalize
  refs and limits only; existing contexts keep runtime behavior.

## Rollback Plan

If Phase 63 implementation causes regressions:

- Revert code changes in new `AgenticWorkflows` policy modules and runtime
  compiler/trace integrations.
- Revert schema and fixture changes if they break validation compatibility.
- Keep existing live chat runtime unchanged; no production traffic should
  depend on Phase 63 unless a later migration phase explicitly adopts it.
- Existing workflow-version rows remain safe because Phase 63 should use the
  existing `context_memory_policy` JSONB field and append-only workflow
  versions. If bad versions were created in development or staging, create a
  corrected immutable version or reassign the surface to a prior valid version.
- If roadmap/docs were updated prematurely, revert only the Phase 63 status
  notes and keep the child plan for correction.

## Handoff To Later Phases

- Phase 64 can use normalized policy metadata for admin upload, preview, diff,
  and validation presentation without exposing raw prompt or customer data.
- Phase 65 can simulate context policy, show selected memory/retrieval policy
  overlays, and replay safe traces without raw payloads.
- Phase 66 can include context, memory, retrieval, prompt-manifest, and
  knowledge-scope changes in eval and rollout gates.
- Phase 67 can use the Phase 63 compiled policy contract when migrating the
  current storefront `planned_tool_answer` workflow template to persisted
  assignments.
