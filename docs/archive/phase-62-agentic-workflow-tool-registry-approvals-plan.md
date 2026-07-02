# Plan: Phase 62 Agentic Workflow Tool Registry, Grants, Approvals, And Side-Effect Classes

**Generated**: 2026-07-02
**Estimated Complexity**: High / Security-Sensitive Runtime Authorization,
Workflow Artifact Contracts, Tool Boundary Hardening
**Status**: Planned
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Overview

Phase 62 is the next Agentic Workflow Builder child plan after the completed
Phase 57 research contract, completed Phase 58 source-bundle and compiler
contract, completed Phase 59 persistence and assignment model, completed Phase
60 schema-routing validation work, and completed Phase 61 shadow runtime
engine.

This phase should add a backend-owned tool authorization layer for workflow
versions. It should define an app-managed system tool registry, normalize and
validate workflow tool grants, classify tools by side-effect class, block
approval-required grants without server-owned approval state, and prove
fail-closed runtime behavior in the Phase 61 shadow runtime path.

Phase 62 must not migrate live chat execution to persisted workflow
assignments. The current storefront `planned_tool_answer` runtime remains the
live path until Phase 67 or a later explicit migration phase. This phase
hardens the builder and shadow runtime contract so a later live migration can
reuse the same grant and approval decisions instead of trusting a static tool
list or model output.

Each sprint must be completed, validated, and committed before starting the
next sprint.

## User Decisions Resolved For This Plan

The following decisions were confirmed on 2026-07-02 and are the Phase 62
implementation boundary:

- Enforcement depth: **Backend shadow**. Build backend registry, grant,
  approval, validation, and shadow runtime enforcement. Do not change live chat
  behavior.
- Registry and grant storage: **Artifacts first**. Keep the system registry
  app-managed. Keep workflow grants inside the source bundle and compiled
  workflow artifacts. Do not add database tables unless implementation proves a
  hard need.
- Approval scope: **Policy only**. Add approval policy structs, compiler and
  runtime blocking, safe metadata, and future-tool examples. Do not add
  operator approval UI or persisted approval request workflows.
- First executable grant: **Current read-only storefront catalog grant**.
  Cover `search_catalog`, `search_products`, `get_product_context`, and
  `get_live_facts` for the current workflow shape.
- Side-effect taxonomy: **Full taxonomy now, executable read-only only**.
  Preserve the existing schema-side taxonomy:
  `read_only`, `write`, `external_side_effect`, `money`, `admin`, and
  `destructive`. Only `read_only` tools are executable in Phase 62.
- Validation target: **Fail closed twice**. Validate grants during
  source-bundle and runtime compilation, and authorize model tool calls again
  immediately before shadow execution.
- Live chat migration: **Out of scope**. Phase 67 owns live runtime migration.
- Plan output: **Robust implementation plan** with sprints, atomic tasks, file
  paths, validation commands, risks, rollback, and roadmap/documentation
  updates.

Terminology note: the questionnaire used `external_read` as a possible class,
but the current source-bundle schema already defines `external_side_effect`.
Phase 62 should not casually rename that public artifact enum. `get_live_facts`
is still treated as `read_only` for side-effect purposes because it reads
server-authorized volatile facts and does not mutate external commerce state.
If implementation needs to distinguish network reads from local reads, add
safe metadata such as `external_dependency: true` inside the registry rather
than changing the side-effect enum.

## Why Phase 62 Is Next

`docs/plans/agentic-workflow-builder-roadmap.md` marks Phase 61 as complete as
a shadow/runtime MVP and lists the full tool registry, grants, approvals, and
side-effect classes as still deferred.

Phase 62 is now the right next phase because:

- Phase 58 already introduced source-bundle `tool_grants` metadata and stable
  issue vocabulary such as `missing_tool_grant_ref`.
- Phase 59 already added safe JSONB fields for `tool_grant_refs` and
  `approval_policy` on immutable workflow versions, so Phase 62 does not need
  new persistence tables for the first pass.
- Phase 60 validates schemas, predicates, mappings, and safe reports, but does
  not semantically validate tool grants against a backend registry.
- Phase 61 executes compiled workflow contracts in a shadow runtime, but it
  only carries `tool_grant_ref` strings on runtime nodes. It does not yet
  compile grant bodies, authorize tool calls against a grant, classify
  side-effects, or block approval-required tools.
- Later phases need this boundary before admin builder UX, simulation, trace
  replay, eval gates, rollout gates, and current-runtime migration can safely
  expose workflow-authored tool selections.

## Phase 57 To Phase 61 Context To Preserve

Settled architecture decisions:

- `Agent` means one LLM attempt definition.
- Agent type remains limited to `text`, `json`, and `tools`.
- Names such as `planner`, `tool_orchestrator`, and `final_answer` are
  workflow-authored identifiers, not platform roles.
- Backend operations such as context assembly, memory reads, tool execution,
  validation, audit projection, retry, fallback, approval, and budget guards
  are not agents.
- A `tools` agent may produce provider-native tool calls or tool-selection
  intent, but actual tool execution remains backend-owned.
- Model output must never authorize tools, data access, tenant scope,
  organization scope, side effects, approvals, or privileged actions.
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
  payloads, credentials, tokens, token digests, authorization headers, and
  hidden reasoning must not be stored in runtime state, trace metadata, tests,
  fixtures, logs, LiveView assigns, browser payloads, validation reports, or
  workflow artifacts.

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
  immutable workflow versions, activation, active assignment resolution, and
  rollback.
- `AgenticWorkflows.validate_and_create_version/3` validates source-bundle
  artifacts before creating valid or invalid workflow-version snapshots.
- `AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion` already has
  safe JSONB fields for `tool_grant_refs` and `approval_policy`.
- `AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety` rejects unsafe
  prompt, message, provider, tool, credential, token, authorization, and hidden
  reasoning payloads before persistence.
- `AgenticAssistantPlatformVe.AgenticWorkflows.SourceBundleValidator`
  validates metadata only. Its module boundary explicitly does not execute
  workflow nodes, invoke LLM providers, run tools, or authorize data access.
- `AgenticAssistantPlatformVe.AgenticWorkflows.SchemaValidator` wraps the
  `jsv` dependency selected in Phase 60. Phase 62 should reuse this wrapper for
  tool argument schemas instead of adding another validator.

Existing tool metadata contracts:

- `docs/schemas/agentic-workflow-builder/sidecar.schema.json` already requires
  a top-level `tool_grants` array.
- The current sidecar fixture already contains
  `grant.storefront_catalog_read_only` with `side_effect_class: read_only`,
  `approval_required: false`, and tool refs for `search_catalog`,
  `search_products`, `get_product_context`, and `get_live_facts`.
- `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
  carries `tool_grant_ref` on agent and operation nodes, but Phase 61 runtime
  structs do not yet compile full grant bodies into the executable contract.
- The existing side-effect enum is `read_only`, `write`,
  `external_side_effect`, `money`, `admin`, and `destructive`.

Existing runtime context:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler` compiles
  validated `compiled_workflow_json` into runtime structs and rejects unsafe
  artifacts, unsupported node kinds, unsupported agent types, missing hard
  limits, invalid schema refs, invalid predicates, and unsafe audit
  projections.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Node` already stores
  `tool_grant_ref` and `side_effect_class`.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow` does
  not yet store normalized tool grant definitions.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace` allowlists
  `tool_grant_ref`, but not yet side-effect class, approval requirement, tool
  authorization status, or rejected tool names.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter`
  proves deterministic fake-provider parity for the current graph shape, but
  currently does not authorize tool calls against grant bodies.

Existing chat and LLM tool runtime:

- `AgenticAssistantPlatformVe.LLM.Tools` defines current system tool specs:
  `search_catalog`, `search_products`, `get_product_context`, and
  `get_live_facts`.
- `AgenticAssistantPlatformVe.LLM.Tool` stores provider-facing tool name,
  description, JSON parameter schema, and safe metadata.
- `AgenticAssistantPlatformVe.LLM.ToolExecutor` executes known tools
  server-side and returns bounded public output.
- `AgenticAssistantPlatformVe.LLM.ToolPlanExecutor` executes server tool
  plans and preserves tenant and organization runtime scopes.
- `AgenticAssistantPlatformVe.Chat.Runtime.NativeToolOrchestratorPhase`
  normalizes provider tool calls, decodes arguments, runs tools server-side,
  and writes safe workflow-step metadata.
- Live chat still uses the current static `planned_tool_answer` runtime and
  must remain unchanged in Phase 62.

Existing tests:

- Builder validation and persistence tests live under
  `test/agentic_assistant_platform_ve/agentic_workflows/`.
- Runtime compiler and shadow engine tests live under
  `test/agentic_assistant_platform_ve/agentic_workflows/runtime/`.
- Current tool execution tests live under
  `test/agentic_assistant_platform_ve/llm/tool_executor_test.exs` and
  `test/agentic_assistant_platform_ve/llm/tool_plan_executor_test.exs`.
- Current live chat runtime characterization tests live under
  `test/agentic_assistant_platform_ve/chat/runtime/`.

## Accepted Design Decisions For Phase 62

- Add the registry and grant authorization code under the
  `AgenticWorkflows` bounded context because grants are workflow-version
  contracts.
- Treat `LLM.Tools` as the current provider-facing tool spec source. The new
  registry may wrap those definitions, but `LLM.Tools` should not depend on
  `AgenticWorkflows` in Phase 62.
- Keep actual tool execution in existing backend-owned tool modules. Phase 62
  authorizes tool calls; it does not create a new tool execution engine.
- Compile normalized tool grant bodies into the runtime contract so shadow
  runtime authorization can resolve a grant without reading mutable workflow
  rows.
- Keep grant definitions safe: grant IDs, tool names, schema versions, schema
  hashes, side-effect class, approval requirement, argument policy, result
  projection, safe handler refs, and safe tags only.
- Keep tool arguments and raw tool results out of persisted artifacts, runtime
  trace, validation reports, workflow-step metadata, logs, and tests.
- Keep one side-effect class per grant in Phase 62. Reject mixed-risk grants
  unless a future plan explicitly designs per-tool mixed grants.
- Require high-impact classes to be approval-required:
  `write`, `external_side_effect`, `money`, `admin`, and `destructive`.
- Allow only `read_only` grants to be executable in Phase 62.
- Treat all approval state as server-owned. Model output, graph metadata, or
  client params cannot satisfy approval requirements.
- Use policy-only approval support in Phase 62. Do not add approval database
  tables, LiveViews, APIs, or operator decision workflows.
- Preserve the current live chat path. Do not make
  `Chat.Runtime.PlannedWorkflow.run/1`,
  `NativeToolOrchestratorPhase`, or widget chat routes depend on workflow
  assignments or grants by default.
- Do not add dependencies unless implementation discovers a hard need.

## Out Of Scope

Phase 62 does not own:

- live chat migration to persisted assignments
- feature-flagged live tool-grant enforcement
- admin builder UI, upload UI, diff UI, preview screens, or browser routes
- operator approval UI or approval request persistence
- production or staging bootstrap seed for `planned_tool_answer`
- eval gates, rollout gates, canary logic, kill switches, or activation
  blockers
- cart mutation, checkout, order mutation, product mutation, support handoff,
  admin CRUD, email sending, destructive actions, or money movement
- arbitrary graph-authored code execution
- prompt editing or prompt-body storage
- new public widget API contracts
- exposing workflow contracts, tool args, raw tool results, prompt bodies, or
  provider payloads to browsers
- replacing `LLM.ToolExecutor` or `LLM.ToolPlanExecutor`
- changing OpenRouter, OpenAI, or provider API usage

## Prerequisites

Read and preserve:

- `AGENTS.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- `docs/agentic-workflow-schema-routing-contract.md`
- `docs/security.md`
- `docs/organization-tenant-model.md`
- `docs/ecommerce-integration-contract.md`
- `docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`
- `docs/archive/phase-58-agentic-workflow-source-bundle-and-compiler-contract-plan.md`
- `docs/archive/phase-59-agentic-workflow-persistence-versioning-assignment-plan.md`
- `docs/archive/phase-60-agentic-workflow-schema-routing-plan.md`
- `docs/archive/phase-61-agentic-workflow-runtime-engine-plan.md`

Inspect before implementation:

- `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/artifact_safety.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/validation_report.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_version.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiled_workflow.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/node.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/trace.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/engine.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_adapter.ex`
- `lib/agentic_assistant_platform_ve/llm/tool.ex`
- `lib/agentic_assistant_platform_ve/llm/tools.ex`
- `lib/agentic_assistant_platform_ve/llm/tool_executor.ex`
- `lib/agentic_assistant_platform_ve/llm/tool_plan_executor.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase.ex`
- `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- `test/support/fixtures/agentic_workflows_fixtures.ex`
- `test/agentic_assistant_platform_ve/agentic_workflows/`
- `test/agentic_assistant_platform_ve/agentic_workflows/runtime/`
- `test/agentic_assistant_platform_ve/llm/tool_executor_test.exs`
- `test/agentic_assistant_platform_ve/llm/tool_plan_executor_test.exs`
- `test/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`

No external documentation retrieval is expected for Phase 62. The phase should
reuse local JSON Schema validation, Phoenix/Ecto conventions, and existing
tool execution modules. If implementation introduces a new dependency or uses
version-sensitive API behavior not already exercised by the project, retrieve
current official docs before implementing that specific dependency or API use.

## Proposed Runtime Architecture

Add a small tool authorization layer inside the existing builder context. The
exact module split can change during implementation if nearby code shows a
smaller cleaner shape, but the responsibilities should stay separate:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolDefinition`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Registry`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolGrant`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ApprovalPolicy`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Tools.Authorizer`
- `AgenticAssistantPlatformVe.AgenticWorkflows.Tools.ToolCall`

Responsibilities:

- `ToolDefinition` holds safe registry metadata for one backend-owned system
  tool: name, source, schema version, schema hash, parameter schema,
  side-effect class, approval requirement, scope kinds, handler ref,
  argument policy, result projection, and safe tags.
- `Registry` exposes app-managed definitions for the current catalog tools by
  wrapping or normalizing `AgenticAssistantPlatformVe.LLM.Tools.registered/0`.
- `ToolGrant` normalizes source-bundle and compiled workflow grant metadata,
  validates that every granted tool exists in `Registry`, validates schema
  versions and hashes, and projects safe persistence metadata.
- `ApprovalPolicy` classifies whether a grant or tool call requires approval,
  whether the current phase can satisfy it, and which safe blocking reason
  should be emitted.
- `Authorizer` checks a proposed model tool call or tool-selection intent
  against the compiled workflow, runtime node, grant, side-effect policy,
  current trusted runtime scope, argument schema, and server-owned approval
  state.
- `ToolCall` normalizes provider-native calls and internal tool-selection maps
  into a safe in-memory shape for authorization. It must not persist raw args.

Phase 62 should also extend:

- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.CompiledWorkflow` with
  `tool_grants` and `tool_grant_index`.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Compiler` so it compiles
  and validates grant bodies, not only `tool_grant_ref` strings.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Trace` so it can include
  safe grant and approval metadata such as grant ref, side-effect class,
  approval required, authorization status, blocked reason, and bounded tool
  names.
- `AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.PlannedToolAnswerAdapter`
  so shadow tool-call examples are authorized before the fake execute-tools
  node succeeds.

## Supported Phase 62 Tool Subset

Executable system tools:

- `search_catalog`
- `search_products`
- `get_product_context`
- `get_live_facts`

Executable grant:

- `grant.storefront_catalog_read_only`

Executable side-effect class:

- `read_only`

Compiled grant rules:

- grant ID must match `grant.<scope>_<capability>_<side_effect_class>` style
  already documented by Phase 57 and Phase 58 contracts
- grant side-effect class must be a known enum
- grant approval requirement must be consistent with side-effect class
- all grant tools must exist in the app-managed registry
- all grant tool schemas must match registry schema versions and hashes
- grant argument policy must be known and safe
- grant result projection must be known and safe
- grant metadata must pass `ArtifactSafety.safe?/1`
- a `tools` agent must reference an existing grant
- an `execute_tools` operation must reference an existing grant
- referenced agent and operation grants must match or be explicitly compatible

Runtime authorization rules:

- unknown tool call: reject before execution
- ungranted tool call: reject before execution
- malformed provider tool call: reject before execution
- invalid JSON arguments: reject before execution
- arguments that fail the registry schema: reject before execution
- side-effect class not executable in Phase 62: reject before execution
- approval-required grant without server-owned approval state: reject before
  execution
- tenant or organization runtime scope mismatch: reject before execution
- unsafe metadata projection: reject before trace/audit persistence

Approval-required example:

- Add a safe non-executable future example such as
  `grant.tenant_admin_read_write_approval_required` or
  `grant.admin_customer_note_write_approval_required`.
- The example must use safe fake metadata only.
- The example must prove compiler/runtime blocking and safe issue reporting.
- The example must not execute any write/admin/destructive behavior.

## Sprint 1: Contract, Registry Shape, And Safe Metadata

**Goal**: Document the Phase 62 contract and add the app-managed registry
shape for current backend-owned tools.
**Commit**: `docs(agentic_workflows): define tool registry grant contract`
**Demo/Validation**:

- A contract document explains registry entries, grant normalization,
  side-effect taxonomy, approval policy, safe metadata, and out-of-scope
  live migration.
- A focused registry test can list current catalog tools with deterministic
  schema hashes and side-effect classifications.
- No live chat behavior changes.

### Task 1.1: Add The Phase 62 Contract Document

- **Location**:
  - `docs/agentic-workflow-tool-registry-approvals-contract.md`
- **Description**: Add a concise but complete implementation contract for
  system tool registry entries, tool grants, side-effect classes, approval
  policy, runtime authorization decisions, safe trace metadata, and future
  approval UI handoff.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Contract explicitly states that tool execution remains backend-owned.
  - Contract states that model output cannot authorize tools, scopes,
    side-effects, or approvals.
  - Contract preserves the existing side-effect enum names from
    `sidecar.schema.json`.
  - Contract identifies `grant.storefront_catalog_read_only` as the only
    executable Phase 62 grant.
  - Contract states that approval-required examples are blocked and
    non-executable in this phase.
  - Contract forbids raw tool args, raw tool results, credentials, tokens,
    provider payloads, prompts, customer messages, and hidden reasoning in
    persisted artifacts, traces, logs, LiveView assigns, browser payloads, and
    validation reports.
- **Validation**:
  - Proofread against the roadmap and existing Phase 57-61 contracts.
  - `rg -n "raw_prompt|provider_request|provider_response|authorization|token|secret|credential|customer_message|tool_payload" docs/agentic-workflow-tool-registry-approvals-contract.md`
    should only find prohibition language.

### Task 1.2: Add Registry Structs And App-Managed Definitions

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/tools/tool_definition.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/tools/registry.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/tools/registry_test.exs`
- **Description**: Add safe registry structs and app-managed registry
  functions for the current catalog tools. Reuse `LLM.Tools.registered/0` as
  the source of provider-facing name, description, and parameter schema. Add
  workflow authorization metadata in the registry wrapper.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Registry returns definitions for `search_catalog`, `search_products`,
    `get_product_context`, and `get_live_facts`.
  - Each definition has a deterministic schema hash over canonical parameters.
  - Each definition has a schema version that is not only `"current"` unless
    the implementation records a deterministic hash alongside it.
  - Each definition has `side_effect_class: "read_only"` for Phase 62.
  - `get_live_facts` records safe metadata indicating it depends on
    server-side credentials or external facts without exposing credentials.
  - Each definition has known argument and result projection policies.
  - Registry lookup fails closed for unknown tool names.
  - Tests prove registry metadata is `ArtifactSafety.safe?/1`.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/registry_test.exs`

### Task 1.3: Define Side-Effect And Approval Policy Rules

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/tools/approval_policy.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/tools/approval_policy_test.exs`
- **Description**: Add pure policy functions for side-effect class ordering,
  approval requirement, and Phase 62 executability.
- **Dependencies**: Task 1.2.
- **Acceptance Criteria**:
  - Known side-effect classes are exactly `read_only`, `write`,
    `external_side_effect`, `money`, `admin`, and `destructive`.
  - `read_only` may be non-approval and executable.
  - `write`, `external_side_effect`, `money`, `admin`, and `destructive`
    require approval and are not executable in Phase 62.
  - Unknown side-effect classes fail closed.
  - Policy returns stable safe reason codes such as
    `approval_required`, `side_effect_class_not_executable`, and
    `unknown_side_effect_class`.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/approval_policy_test.exs`

### Task 1.4: Add Safe Issue Codes To Validation Report Vocabulary

- **Location**:
  - `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/validation_report.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
    or a new focused validation-report test
- **Description**: Extend the safe issue vocabulary for semantic tool grant
  validation and runtime authorization failures.
- **Dependencies**: Task 1.3.
- **Acceptance Criteria**:
  - Adds stable codes such as `unknown_tool_grant_ref`, `invalid_tool_grant`,
    `unknown_tool_ref`, `tool_schema_hash_mismatch`,
    `invalid_tool_argument_schema`, `tool_side_effect_class_mismatch`,
    `tool_approval_policy_required`, `tool_approval_missing`,
    `unauthorized_tool_call`, and `unsafe_tool_grant_metadata`.
  - Validation report projections may include safe fields such as
    `tool_grant_ref`, `tool_name`, `side_effect_class`,
    `approval_required`, and `tool_authorization_status`.
  - Validation reports still cannot include tool arguments or raw tool
    results.
- **Validation**:
  - `jq . docs/schemas/agentic-workflow-builder/validation-report.schema.json`
  - Focused validation report tests.

## Sprint 2: Tool Grant Normalization And Source-Bundle Validation

**Goal**: Validate workflow-authored tool grants against the app-managed
registry before a workflow version can become valid.
**Commit**: `feat(agentic_workflows): validate workflow tool grants`
**Demo/Validation**:

- The current sidecar grant validates against the registry.
- Unknown grants, unknown tools, mismatched schema hashes, unsafe metadata,
  missing approval policy, and invalid side-effect classes produce safe
  validation issues.
- Invalid snapshots can be persisted for review without becoming executable.

### Task 2.1: Add ToolGrant Normalization

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/tools/tool_grant.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/tools/tool_grant_test.exs`
- **Description**: Normalize sidecar and compiled grant maps into a safe
  `ToolGrant` struct and validate them against `Registry`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Normalizes `grant.storefront_catalog_read_only`.
  - Rejects grants with unsafe IDs, unknown side-effect class, unknown tools,
    duplicate tool names, unsafe metadata, empty tool lists, unknown argument
    policies, and unknown result projections.
  - Rejects mixed side-effect grants in Phase 62.
  - Validates that non-read-only grants require approval.
  - Validates schema version and hash when present.
  - Produces safe issue structs/messages without raw tool args or results.
  - Provides a safe persistence projection for `workflow_versions.tool_grant_refs`.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/tool_grant_test.exs`

### Task 2.2: Extend SourceBundleValidator With Semantic Grant Validation

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- **Description**: Validate top-level `tool_grants` semantically after JSON
  Schema shape validation. Ensure every `tools` agent and `execute_tools`
  operation references a known grant.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Valid current sidecar passes.
  - `tools` agents without grants still fail with `missing_tool_grant_ref`.
  - Unknown grant refs fail with `unknown_tool_grant_ref`.
  - Unknown tool names fail with `unknown_tool_ref`.
  - Grants with high-impact side-effect classes and
    `approval_required: false` fail.
  - Approval-required grant examples validate as metadata only when marked
    non-executable or future-only according to the contract.
  - Validation reports do not echo raw args, raw results, prompts, customer
    messages, provider payloads, credentials, tokens, or hidden reasoning.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`

### Task 2.3: Persist Safe Grant And Approval Summaries

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_version.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
    or `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- **Description**: Populate existing `tool_grant_refs` and `approval_policy`
  JSONB fields from validated source-bundle metadata.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - No migration is added unless implementation proves existing fields are
    insufficient.
  - Valid versions store safe summaries containing grant ID, side-effect
    class, approval flag, tool names, schema versions/hashes, argument policy,
    and result projection only.
  - Invalid review snapshots may store safe validation report metadata but
    cannot become active.
  - Persistence rejects unsafe grant or approval metadata.
  - Tenant and organization owner scoping remains unchanged.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`

### Task 2.4: Update Canonical Fixtures And Schemas

- **Location**:
  - `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`
- **Description**: Update the sidecar schema and fixture only as needed for
  Phase 62 semantic grant validation. Prefer adding safe optional fields such
  as schema hash or registry ref over breaking existing Phase 58 fixture
  semantics.
- **Dependencies**: Task 2.3.
- **Acceptance Criteria**:
  - `grant.storefront_catalog_read_only` remains the canonical executable
    grant.
  - Tool refs include enough information to detect registry/schema mismatch.
  - Fixture metadata remains safe and contains no raw tool arguments or raw
    tool results.
  - `jq` validates all changed JSON files.
- **Validation**:
  - `jq . docs/schemas/agentic-workflow-builder/sidecar.schema.json`
  - `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  - `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

## Sprint 3: Compiled Workflow Grant Contract And Runtime Compiler

**Goal**: Carry normalized grants into executable compiled workflow contracts
and fail closed before shadow runtime execution.
**Commit**: `feat(agentic_workflows): compile workflow tool grants`
**Demo/Validation**:

- Runtime-safe compiled workflow fixtures include normalized tool grants.
- `Runtime.Compiler` rejects missing, unknown, mismatched, approval-invalid,
  and unsafe grants before returning `CompiledWorkflow`.
- Runtime structs expose a grant index for shadow authorization.

### Task 3.1: Extend The Compiled Workflow Schema And Fixture

- **Location**:
  - `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
  - `test/support/fixtures/agentic_workflows_fixtures.ex`
- **Description**: Add safe compiled `tool_grants` metadata to compiled
  workflow JSON and runtime-safe test fixtures.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - Compiled artifact contains normalized safe grant metadata.
  - Runtime-safe fixture helper produces concrete schema hashes, registry refs,
    and no example-only flags.
  - The docs compiled example may remain example-only, but its grant metadata
    should mirror the source bundle safely.
  - Existing Phase 61 tests still reject example-only docs artifacts.
- **Validation**:
  - `jq . docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
  - `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`

### Task 3.2: Extend Runtime Structs With Grant Indexes

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiled_workflow.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/node.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`
- **Description**: Add runtime fields for normalized grants and a grant lookup
  index. Keep runtime structs plain Elixir data with no process ownership.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - `CompiledWorkflow` stores `tool_grants` and `tool_grant_index`.
  - Runtime structs store only safe metadata.
  - Nodes referencing `tool_grant_ref` can resolve that ref through the
    compiled workflow.
  - Structs still do not store raw prompts, raw messages, provider payloads,
    raw tool payloads, credentials, tokens, token digests, authorization
    headers, or hidden reasoning.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`

### Task 3.3: Compile And Validate Grants In Runtime.Compiler

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`
- **Description**: Teach the runtime compiler to normalize compiled grants,
  validate them against the registry, and cross-check agent and operation node
  refs.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Rejects compiled workflows missing top-level grant metadata when nodes
    reference grants.
  - Rejects unknown grant refs on `tools` agents and `execute_tools`
    operations.
  - Rejects grants with unknown tool names, schema mismatch, unsafe metadata,
    invalid side-effect class, or invalid approval policy.
  - Rejects grant mismatch between a `tools` agent and its paired
    `execute_tools` operation unless the contract explicitly allows
    compatibility.
  - Rejects approval-required grants as non-executable when a runtime path
    tries to use them in Phase 62.
  - Error tuples use stable safe issue codes.
- **Validation**:
  - Runtime compiler tests for success and each failure class.
  - Existing runtime compiler failures continue to pass.

### Task 3.4: Keep Existing Live Runtime Characterization Stable

- **Location**:
  - `test/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`
- **Description**: Add or preserve characterization assertions proving Phase
  62 does not change the live static chat path.
- **Dependencies**: Task 3.3.
- **Acceptance Criteria**:
  - Live chat tests do not require persisted workflow assignments.
  - `NativeToolOrchestratorPhase` still normalizes and executes current tools
    as before.
  - No live chat module depends on the new registry for default behavior.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`

## Sprint 4: Shadow Runtime Tool Authorization

**Goal**: Authorize tool calls against compiled workflow grants before shadow
execute-tools nodes can succeed.
**Commit**: `feat(agentic_workflows): authorize shadow workflow tool calls`
**Demo/Validation**:

- A shadow `planned_tool_answer` run succeeds when using granted read-only
  catalog tools.
- A shadow run rejects an unauthorized `checkout` or admin tool call before
  execution.
- Runtime trace metadata records safe authorization outcomes without raw
  arguments or raw results.

### Task 4.1: Add ToolCall Normalization

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/tools/tool_call.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/tools/tool_call_test.exs`
- **Description**: Normalize provider-native tool calls and internal
  `%{tool: name, arguments: args}` maps into a safe in-memory authorization
  shape.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Supports provider-native function-call maps with JSON string arguments.
  - Supports internal tool-selection maps.
  - Rejects malformed calls and invalid JSON arguments.
  - Does not persist or expose raw arguments in error metadata.
  - Provides bounded safe projections such as tool name, argument hash,
    argument field names, and error code only.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/tool_call_test.exs`

### Task 4.2: Add Authorizer

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer_test.exs`
- **Description**: Validate normalized tool calls against a compiled workflow,
  runtime node, tool grant, registry definition, side-effect policy, trusted
  scope, argument schema, and optional server-owned approval state.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Allows current read-only catalog calls under
    `grant.storefront_catalog_read_only`.
  - Rejects unknown tools.
  - Rejects known but ungranted tools.
  - Rejects invalid arguments using `SchemaValidator`.
  - Rejects high-impact side-effect classes in Phase 62.
  - Rejects approval-required calls without server-owned approval state.
  - Rejects attempts to satisfy approval through model output or tool args.
  - Returns safe decisions such as `{:ok, authorized_calls, metadata}` or
    `{:error, issue, metadata}` without raw args/results.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer_test.exs`

### Task 4.3: Integrate Authorization Into PlannedToolAnswerAdapter

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_adapter.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/engine_test.exs`
- **Description**: Require shadow `tools` or `execute_tools` paths to
  authorize tool calls against the compiled grant before fake tool execution
  marks evidence ready.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Existing happy-path fake-provider parity still passes.
  - Authorized catalog tool-call examples pass.
  - Unauthorized tool-call examples fail before execute-tools success.
  - Failed authorization routes to a public-safe failure or compile/runtime
    error according to the current engine contract.
  - Adapter remains deterministic and does not call live providers or execute
    real external tools.
  - Live chat remains unchanged.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/planned_tool_answer_parity_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/engine_test.exs`

### Task 4.4: Extend Safe Runtime Trace Metadata

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/trace.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/engine.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/state_condition_trace_test.exs`
- **Description**: Add bounded, allowlisted metadata for tool authorization
  results.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Trace may include grant ref, side-effect class, approval required,
    authorization status, blocked reason, and bounded tool names.
  - Trace never includes raw arguments, raw results, prompts, customer
    messages, provider payloads, credentials, tokens, token digests,
    authorization headers, or hidden reasoning.
  - Unsafe metadata is dropped or replaced with a safe fallback.
  - Existing trace metadata remains backward-compatible.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/state_condition_trace_test.exs`

## Sprint 5: Approval-Gated Future Tool Example

**Goal**: Prove high-impact tool grants are represented safely and blocked
without server-owned approval state.
**Commit**: `feat(agentic_workflows): block approval-gated tool grants`
**Demo/Validation**:

- A future admin/write grant example validates as safe metadata when marked
  future-only or non-executable.
- Any attempt to compile or execute it as an active executable grant fails
  closed.
- The blocked decision is visible through safe validation/runtime metadata.

### Task 5.1: Add Non-Executable Approval-Gated Example Fixture

- **Location**:
  - `test/fixtures/agentic_workflows/` if a test-only fixture directory is
    clearer
  - or `test/support/fixtures/agentic_workflows_fixtures.ex`
  - optionally `docs/fixtures/agentic-workflow-builder/` only if the contract
    needs a docs example
- **Description**: Add a safe fixture for a future approval-required tool
  grant such as an admin/write grant. Keep it non-executable and free of real
  customer, tenant, credential, or provider data.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Example uses fake safe tool names and safe metadata only, or references a
    registry stub explicitly marked non-executable.
  - Example has a high-impact side-effect class and `approval_required: true`.
  - Example contains no raw args, raw results, credentials, tokens, prompts,
    provider payloads, customer messages, or hidden reasoning.
  - Example is not accidentally accepted as an executable Phase 62 grant.
- **Validation**:
  - Focused fixture tests.
  - `rg -n "token|secret|credential|authorization|raw_prompt|provider_request|provider_response|customer_message" test/fixtures/agentic_workflows docs/fixtures/agentic-workflow-builder`
    should only find existing prohibition or safe synthetic labels.

### Task 5.2: Add Approval Blocking Tests

- **Location**:
  - `test/agentic_assistant_platform_ve/agentic_workflows/tools/approval_policy_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer_test.exs`
  - `test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`
- **Description**: Prove approval-required grants are blocked without
  server-owned approval state.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Compiler or runtime rejects executable approval-required grants according
    to the contract.
  - Authorizer rejects approval-required tool calls without server-owned
    approval state.
  - Tool arguments cannot fake approval state.
  - Model output cannot fake approval state.
  - Safe issue codes are stable and do not echo sensitive payloads.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/approval_policy_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools/authorizer_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`

### Task 5.3: Document The Future Approval Handoff

- **Location**:
  - `docs/agentic-workflow-tool-registry-approvals-contract.md`
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: Document what Phase 62 intentionally leaves for later
  approval UI, approval persistence, audit event integration, and live
  enforcement.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Roadmap still keeps Phase 64 admin UX, Phase 65 audit replay, Phase 66
    eval/rollout gates, and Phase 67 live migration as later phases.
  - Contract identifies the future data model questions without guessing
    implementation details.
  - Documentation does not imply admin/write tools are executable.
- **Validation**:
  - Proofread changed docs.
  - `rg -n "Phase 62|tool registry|approval" docs/plans/agentic-workflow-builder-roadmap.md docs/agentic-workflow-tool-registry-approvals-contract.md`

## Sprint 6: Documentation, Full Verification, And Handoff

**Goal**: Finish Phase 62 with clear docs, focused tests, full project gate,
and a safe handoff to Phase 63.
**Commit**: `docs(agentic_workflows): complete phase 62 tool grants`
**Demo/Validation**:

- Phase 62 roadmap status and completed output are documented.
- Focused tool, source-bundle, runtime compiler, shadow runtime, and live
  characterization tests pass.
- `mix precommit` passes before handoff unless the environment cannot support
  it.

### Task 6.1: Update Roadmap Completion Notes

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
- **Description**: After implementation and validation, mark Phase 62 complete
  and summarize completed output, established decisions, and deferred work.
- **Dependencies**: Sprints 1-5 complete and validated.
- **Acceptance Criteria**:
  - Phase 62 status changes from planned to complete only after validation.
  - Completed output lists contract doc, registry modules, grant validation,
    compiled workflow grant support, shadow runtime authorization, tests, and
    docs/fixture updates.
  - Deferred list still includes live chat migration, UI, approval
    persistence, eval gates, rollout gates, and production seed.
- **Validation**:
  - Proofread roadmap against implementation diff.

### Task 6.2: Update Agent Context Documentation If Needed

- **Location**:
  - `docs/agent-context.md`
  - any other docs index that already tracks new major contracts
- **Description**: Add the Phase 62 contract document to the agent-facing doc
  map if local docs conventions require it.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - New contract document is discoverable from the docs map.
  - No archived historical plan paths are broken.
- **Validation**:
  - `rg -n "agentic-workflow-tool-registry-approvals" docs/agent-context.md docs/plans/agentic-workflow-builder-roadmap.md`

### Task 6.3: Run Focused Test Suite

- **Location**:
  - Test files changed in Sprints 1-5
- **Description**: Run focused tests for the changed builder, registry,
  source-bundle, compiler, runtime, and live characterization paths.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Registry, grant, approval, authorizer, source-bundle, compiler, trace,
    shadow runtime, and live characterization tests pass.
  - Any failure is fixed before broad validation.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime`
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  - `mix test test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`
  - `mix test test/agentic_assistant_platform_ve/llm/tool_executor_test.exs`
  - `mix test test/agentic_assistant_platform_ve/llm/tool_plan_executor_test.exs`

### Task 6.4: Run Full Project Gate

- **Location**:
  - Whole repository
- **Description**: Run the project quality gate after focused tests pass.
- **Dependencies**: Task 6.3.
- **Acceptance Criteria**:
  - `mix precommit` passes.
  - If the environment cannot support the full gate, document the exact
    blocker and the command that should be run locally.
- **Validation**:
  - `mix precommit`

### Task 6.5: Review Diff And Produce Review Gate

- **Location**:
  - Whole repository
- **Description**: Review the final diff and produce the required
  Elixir/Phoenix and AI-agent review gate before handoff.
- **Dependencies**: Task 6.4.
- **Acceptance Criteria**:
  - Diff contains no unrelated refactors, generated asset churn, dependency
    changes, or live runtime migration.
  - Review gate covers code patterns, behavior alignment, tests, data safety,
    security/privacy, browser QA applicability, deployment/observability,
    tools/approvals, state/privacy, eval gaps, and rollout status.
  - Browser QA is marked not applicable unless implementation unexpectedly
    changes browser-visible surfaces.
- **Validation**:
  - `git status --short`
  - `git diff --stat`
  - `git diff --check`
  - Targeted review of changed files.

## Testing Strategy

Use the narrowest useful checks during development, then the full project gate.

Focused test groups:

- Registry and grant tests:
  `mix test test/agentic_assistant_platform_ve/agentic_workflows/tools`
- Source-bundle validation:
  `mix test test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- Persistence summaries:
  `mix test test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
  and `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- Runtime compiler:
  `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime/compiler_test.exs`
- Runtime trace and engine:
  `mix test test/agentic_assistant_platform_ve/agentic_workflows/runtime`
- Existing live path characterization:
  `mix test test/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase_test.exs`
  and `mix test test/agentic_assistant_platform_ve/chat/runtime/planned_workflow_test.exs`
- Existing tool execution safety:
  `mix test test/agentic_assistant_platform_ve/llm/tool_executor_test.exs`
  and `mix test test/agentic_assistant_platform_ve/llm/tool_plan_executor_test.exs`

JSON and docs checks:

```bash
jq . docs/schemas/agentic-workflow-builder/sidecar.schema.json
jq . docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json
jq . docs/schemas/agentic-workflow-builder/validation-report.schema.json
jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json
jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json
jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json
git diff --check
```

Final gate:

```bash
mix precommit
```

Browser QA:

- Not applicable for the planned Phase 62 scope because it is backend/domain,
  docs, schemas, fixtures, and tests only.
- If implementation unexpectedly changes LiveView, templates, JS, CSS,
  navigation, or browser-visible output, run the browser QA gate from the
  project instructions before handoff.

## Potential Risks And Gotchas

- **Risk: Live path accidentally changes.**
  Keep Phase 62 enforcement in source-bundle validation, runtime compiler, and
  shadow adapter paths. Preserve current live chat characterization tests.
- **Risk: Grant metadata becomes execution authority.**
  Grants are permission metadata. The server-owned authorizer must still check
  registry definitions, trusted runtime scope, argument schema, side-effect
  policy, and server-owned approval state before execution.
- **Risk: Tool schema drift hides behind `"current"`.**
  Add deterministic schema hashes or explicit app-managed versions so workflow
  versions can prove which tool schemas were reviewed.
- **Risk: `get_live_facts` leaks credential semantics.**
  Keep credentials server-side. Store only safe facts about the tool such as
  `requires_server_credentials: true`; never store credential values,
  connection setting IDs, tokens, digests, or auth headers in grant metadata.
- **Risk: Approval examples imply admin tools are executable.**
  Mark high-impact examples non-executable and prove runtime blocking. Do not
  add real admin/write handlers in this phase.
- **Risk: Mixed-risk grants become hard to reason about.**
  Reject mixed side-effect grants in Phase 62. A later plan can design
  per-tool mixed grants if needed.
- **Risk: Runtime traces expose args or results.**
  Keep trace keys allowlisted and bounded. Test that raw arguments, raw
  results, prompts, messages, provider payloads, credentials, tokens, auth
  headers, and hidden reasoning are dropped or rejected.
- **Risk: Source-bundle and compiled-workflow contracts diverge.**
  Update sidecar schema, compiled schema, fixtures, source-bundle validator,
  runtime compiler, and tests in the same sprint sequence.
- **Risk: New registry creates duplicate tool source of truth.**
  Let the registry wrap `LLM.Tools` for provider-facing names and parameter
  schemas. Keep workflow-specific authorization metadata in
  `AgenticWorkflows`.
- **Risk: Organization scope is accidentally broadened.**
  Authorizer and tool execution paths must preserve tenant and organization
  runtime scopes. Organization assistants may search only active knowledge
  scope tenants.
- **Risk: Phase 62 grows into UI, persistence, or rollout.**
  Keep approval UI, approval persistence, eval gates, rollout gates, and live
  migration in later phases.

## Rollback Plan

If Phase 62 implementation needs to be reverted:

- Revert new files under
  `lib/agentic_assistant_platform_ve/agentic_workflows/tools/`.
- Revert runtime compiler/struct/trace/adapter changes under
  `lib/agentic_assistant_platform_ve/agentic_workflows/runtime/`.
- Revert source-bundle validator and validation report changes under
  `lib/agentic_assistant_platform_ve/agentic_workflows/`.
- Revert changed JSON schemas under
  `docs/schemas/agentic-workflow-builder/`.
- Revert changed fixtures under
  `docs/fixtures/agentic-workflow-builder/` and any test-only fixture
  directory added for Phase 62.
- Revert Phase 62 contract and roadmap updates:
  `docs/agentic-workflow-tool-registry-approvals-contract.md` and
  `docs/plans/agentic-workflow-builder-roadmap.md`.
- Revert Phase 62 tests under
  `test/agentic_assistant_platform_ve/agentic_workflows/tools/` and focused
  runtime/source-bundle test updates.
- No database rollback should be required if the phase stays within the
  accepted artifact-first storage boundary and reuses existing JSONB fields.
- Because live chat migration is out of scope, rollback should not require
  widget/API/client changes.

## Final Review Gate For Implementation

Before marking Phase 62 complete, produce a concise PASS/FAIL review gate:

- **Code patterns and efficiency**: registry/grant/approval code lives in the
  `AgenticWorkflows` boundary, wraps existing tool specs without duplicating
  execution logic, and avoids broad refactors.
- **Behavior and goal alignment**: shadow runtime enforces grants; live chat
  remains unchanged.
- **Tests context**: focused registry, grant, approval, authorizer,
  source-bundle, compiler, runtime, trace, and live characterization tests
  pass.
- **Database and data safety**: no migration unless justified; existing JSONB
  summaries store safe metadata only.
- **Security and privacy**: tenant/org scoping, tool authorization, approval
  blocking, secret handling, raw args/results, logs, traces, validation
  reports, LiveView assigns, and browser payloads are safe.
- **Tools and approvals**: side-effect classes, schema validation,
  authorization decisions, approval requirements, and blocked future examples
  are explicit and fail closed.
- **Browser QA**: not applicable unless browser-visible files changed.
- **Deployment and observability**: no new processes or queues; trace metadata
  is safe; rollout/live migration remains deferred.
- **Evals and rollout**: eval and rollout gates remain Phase 66; live migration
  remains Phase 67.
