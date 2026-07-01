# Plan: Phase 60 Agentic Workflow Schema Routing And Custom JSON Type Builder

**Generated**: 2026-07-01
**Estimated Complexity**: High / JSON Schema Validation, Workflow Contract
Validation, And Routing Safety
**Status**: Planned
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Overview

Phase 60 is the next Agentic Workflow Builder child plan after the completed
Phase 57 research contract, completed Phase 58 source-bundle/compiler contract,
and completed Phase 59 persistence, versioning, and assignment model.

This phase should make custom strict JSON schemas a first-class workflow
version contract. It should let workflow versions carry safe schema definitions
and hashes, validate JSON-agent output schemas, validate edge predicates that
reference schema fields, validate downstream context mappings, and produce
safe validation reports for schema and routing failures.

Phase 60 must not execute compiled workflows. Phase 61 owns the runtime
compiler and executable engine. Phase 60 can compile and validate schema and
routing metadata enough for persisted workflow versions to be marked `valid`
or `invalid`, but the current storefront `planned_tool_answer` runtime must
continue to run through the existing static modules until the later runtime
migration phase proves parity.

The immediate target is the current storefront workflow:

- planner JSON output: `assistant_turn_plan`
- final-answer JSON output: `assistant_answer`
- schema-driven edge predicates such as
  `planner_initial.output.turn_action == "tool_assessment"`
- safe schema metadata and hashes persisted on `agentic_workflow_versions`

Each sprint must be completed, validated, and committed before starting the
next sprint.

## Why Phase 60 Is Next

`docs/plans/agentic-workflow-builder-roadmap.md` marks Phase 57, Phase 58, and
Phase 59 as complete. Phase 59 explicitly deferred runtime compiler work,
chat-runtime execution through persisted assignments, admin builder UI,
production bootstrap seeding, eval gates, and `Audit.Event` integration.

Phase 60 is now the right next phase because:

- Phase 58 defined Mermaid plus sidecar JSON and compiled workflow JSON, but
  only as docs, schemas, and fixtures.
- Phase 59 created durable workflow definitions, immutable workflow versions,
  safe artifact fields, and active assignments.
- Phase 61 cannot safely execute compiled workflow contracts until schema
  refs, schema hashes, schema-output validation, predicate paths, and
  downstream context mappings are validated first.
- Phase 64 admin upload/preview should receive structured schema and predicate
  validation reports instead of inventing UI-only validators.

## User Decisions Resolved For This Plan

The following decisions were confirmed on 2026-07-01 and should be treated as
the Phase 60 implementation boundary unless a later task explicitly reopens
them:

- Keep Phase 60 scoped to schema and routing validation only. Do not include
  runtime execution, chat runtime migration, admin UI, production seeding,
  eval gates, rollout gates, or activation UX.
- Use a short `jsv` dependency spike. Add `{:jsv, "~> 0.20"}` only if the spike
  confirms it is the best current fit for JSON Schema Draft 2020-12 validation,
  safe error normalization, and the MVP keyword subset.
- Store workflow-owned schemas and hashes inside immutable workflow-version
  artifacts first. Do not add schema-library tables in Phase 60.
- Support both app-managed schemas and future workflow-owned custom schemas in
  the contract, but prove MVP parity with `assistant_turn_plan` and
  `assistant_answer`.
- Add an explicit context API such as `validate_and_create_version/3` for
  source-bundle validation and workflow-version creation, while keeping the
  Phase 59 low-level `create_version/3` path compatible for existing tests and
  internal callers.
- Validate structured predicate condition objects only. Reject arbitrary
  expression strings, executable code, and prompt-prose routing.
- Keep downstream context mapping validation in Phase 60 because Phase 61
  runtime execution depends on validated producer/consumer contracts.
- Keep admin builder UI completely out of Phase 60. Produce validation reports
  and fixtures that Phase 64 can later display.
- Definition of done is focused schema/routing tests, canonical fixture
  validation, existing `AgenticWorkflows` tests, and `mix precommit`.

## Phase 57 To Phase 59 Context To Preserve

Settled architecture decisions:

- `Agent` means one LLM attempt definition.
- Agent type remains limited to `text`, `json`, and `tools`.
- Custom names such as `planner`, `tool_orchestrator`, and `final_answer` are
  workflow-authored identifiers, not platform roles.
- Backend operations such as context assembly, memory reads, tool execution,
  validation, audit projection, retry, fallback, and approval gates are not
  agents.
- Mermaid plus sidecar JSON is the editable source bundle.
- Sidecar JSON is authoritative for execution metadata.
- Compiled workflow JSON is the future backend execution artifact.
- Runtime audit must reference immutable workflow versions, never mutable
  workflow rows.
- Workflow versions can be persisted as `pending`, `valid`, or `invalid`, but
  activation must require `valid`.
- Prompt-body editing is out of MVP scope.
- Prompt bodies, raw customer messages, raw provider payloads, raw tool
  payloads, credentials, tokens, token digests, authorization headers, and
  hidden reasoning must not be stored in schema definitions, validation
  reports, workflow artifacts, assignment metadata, tests, fixtures, logs,
  LiveView assigns, or browser payloads.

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

Existing runtime contracts:

- `AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0` returns
  the current OpenAI-style strict JSON response format for planner decisions.
- `AgenticAssistantPlatformVe.Chat.PlannerDecision.from_response/2` performs
  current bespoke parsing and semantic validation.
- `AgenticAssistantPlatformVe.Chat.RecommendationPresentation.response_format/0`
  returns the current strict JSON response format for final answers.
- `AgenticAssistantPlatformVe.Chat.RecommendationPresentation.normalize_response/3`
  performs current final-answer parsing, normalization, and grounding checks.
- `AgenticAssistantPlatformVe.Chat.Runtime.PlannerPhase` and
  `AgenticAssistantPlatformVe.Chat.Runtime.FinalAnswerPhase` pass those static
  response formats into the current attempt runtime.
- `AgenticAssistantPlatformVe.LLM.AttemptPlan` and workflow-step metadata
  already carry safe structured-output schema metadata such as schema name,
  strict flag, schema hash, and failure category.

Existing builder persistence:

- `AgenticAssistantPlatformVe.AgenticWorkflows` owns workflow definitions,
  workflow versions, activation, active assignment resolution, and rollback.
- `AgenticAssistantPlatformVe.AgenticWorkflows.WorkflowVersion` already stores
  `schema_refs`, `prompt_refs`, `tool_grant_refs`, source artifacts, compiled
  artifacts, validation reports, hashes, and safe metadata.
- `AgenticAssistantPlatformVe.AgenticWorkflows.ArtifactSafety` rejects unsafe
  artifact content before persistence.

Existing dependencies:

- `mix.exs` has no JSON Schema validator dependency today.
- JSON Schema Draft 2020-12 was selected in Phase 58.
- Current Hex package metadata for `jsv` reports latest version `0.20.0`,
  updated 2026-06-26, with the description "A JSON Schema Validator with
  complete support for the latest specifications." HexDocs for `jsv` v0.20.0
  expose `JSV.build/2`, `JSV.validate/3`, `JSV.normalize_error/1`, and document
  `https://json-schema.org/draft/2020-12/schema` as the default meta-schema for
  builds that do not specify `$schema`.
- A short dependency spike should still validate `jsv` as the preferred
  validator before Phase 60 depends on it. If `jsv` cannot satisfy the subset
  needed here or cannot provide safely normalizable errors, stop after the
  spike and update this plan before implementing a weaker home-grown validator.

External docs checked for this plan:

- `https://json-schema.org/draft/2020-12`
- `https://hex.pm/packages/jsv`
- `https://jsv.hexdocs.pm/JSV.html`

## Accepted Design Decisions For Phase 60

- Phase 60 is an implementation phase for schema and routing validation, not a
  runtime execution phase.
- Do not add admin LiveView builder screens. Phase 64 owns authoring UX,
  upload, preview, and diff.
- Do not add production seeding or activate the current source bundle.
  Bootstrap and migration to runtime execution remain later-phase work.
- Do not move `PlannerDecision` or `RecommendationPresentation` out of the
  current runtime path. Phase 60 may add adapters that expose their schemas as
  builder-compatible schema definitions.
- JSON-agent schema definitions must be workflow-version artifacts, with safe
  refs, versions, deterministic hashes, and output projections.
- Schema definitions should use JSON Schema Draft 2020-12, but Phase 60 should
  intentionally validate an MVP subset first: object roots, required fields,
  properties, additionalProperties, string, integer, number, boolean, null,
  array, enum, const, min/max length, min/max items, and nested objects.
- Any unsupported JSON Schema keyword in a workflow-owned schema must fail
  closed with a safe validation issue, not be silently ignored.
- Edge predicate validation must be schema-aware. A predicate that references a
  JSON-agent output path must point to a known field, use an allowed operator
  for that field type, and compare against a value allowed by the schema.
- Downstream context mappings must be validated against producer schema fields
  and consumer input contracts before the workflow version can be `valid`.
- Validation reports must remain safe for admin UI and API clients. They can
  include stable codes, severities, JSON Pointer paths, node IDs, edge IDs,
  schema refs, and concise hints. They must not include raw prompts, raw
  messages, raw provider payloads, raw tool payloads, credentials, tokens, or
  hidden reasoning.
- Deterministic schema hashes should be computed over canonical JSON. Do not
  reuse Phase 58 placeholder hashes once Phase 60 validator code exists.
- Do not add separate schema tables unless implementation discovers a hard
  need. Prefer workflow-version embedded schema metadata and hashes first
  because the roadmap says custom schemas are part of the workflow version
  contract.
- Runtime, admin UI, production seed/bootstrap, activation UX, eval gates,
  rollout gates, and current-runtime migration are explicitly deferred to later
  phases.

## Prerequisites

Read and preserve:

- `AGENTS.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`
- `docs/archive/phase-58-agentic-workflow-source-bundle-and-compiler-contract-plan.md`
- `docs/archive/phase-59-agentic-workflow-persistence-versioning-assignment-plan.md`
- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- `docs/agentic-workflow-persistence-versioning-assignment-contract.md`
- `docs/security.md`

Inspect local implementation patterns before editing:

- `mix.exs`
- `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_version.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/artifact_safety.ex`
- `lib/agentic_assistant_platform_ve/chat/planner_decision.ex`
- `lib/agentic_assistant_platform_ve/chat/recommendation_presentation.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/planner_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/final_answer_phase.ex`
- `lib/agentic_assistant_platform_ve/llm/attempt_plan.ex`
- `lib/agentic_assistant_platform_ve/chat/workflow_step_store.ex`
- `test/support/fixtures/agentic_workflows_fixtures.ex`
- `test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
- `test/agentic_assistant_platform_ve/agentic_workflows/artifact_safety_test.exs`

Use current docs before implementation:

- JSON Schema Draft 2020-12 specification.
- `jsv` HexDocs or package docs for Elixir validation APIs.
- Ecto docs only if context API or changeset behavior is uncertain.

## Planned Outputs

Phase 60 should create or update:

- `docs/agentic-workflow-schema-routing-contract.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`, only after completion to
  mark Phase 60 complete and update handoff notes
- `docs/agent-context.md`, only if the new contract becomes a key active doc
- `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`
- `mix.exs` and `mix.lock`, if the validator spike accepts `jsv`
- `lib/agentic_assistant_platform_ve/agentic_workflows/schema_definition.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/schema_registry.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/schema_validator.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/edge_predicate.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/context_mapping.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator.ex`
- `lib/agentic_assistant_platform_ve/agentic_workflows/validation_report.ex`
- `test/agentic_assistant_platform_ve/agentic_workflows/schema_definition_test.exs`
- `test/agentic_assistant_platform_ve/agentic_workflows/schema_validator_test.exs`
- `test/agentic_assistant_platform_ve/agentic_workflows/edge_predicate_test.exs`
- `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- `test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`

Exact module names may be adjusted to local conventions during
implementation, but keep the bounded context under
`AgenticAssistantPlatformVe.AgenticWorkflows`.

## Non-Goals

- No executable workflow engine.
- No chat runtime migration to persisted workflow assignments.
- No production seed/bootstrap for `planned_tool_answer`.
- No admin LiveView builder UI.
- No upload, preview, diff, activation, or rollback UI.
- No side-effecting tool support.
- No eval gate enforcement.
- No rollout or canary behavior.
- No prompt-body editing or prompt-body storage.
- No storage of raw prompts, raw messages, raw provider payloads, raw tool
  payloads, credentials, tokens, token digests, authorization headers, hidden
  reasoning, or unredacted customer text.
- No arbitrary code execution from schemas, predicates, mappings, or graph
  nodes.

## Sprint 1: Contract And Schema Inventory

**Goal**: Define the Phase 60 schema-routing contract and inventory the
current static JSON response formats as builder-compatible schema definitions.

**Commit**: `docs: define phase 60 schema routing contract`

**Demo/Validation**:

- A reviewer can explain which schema metadata belongs in the source bundle,
  compiled workflow JSON, validation report, and persisted workflow version.
- The current planner and final-answer schemas are identified as the first
  parity schemas.
- Runtime execution remains explicitly deferred.

### Task 1.1: Create the schema-routing contract document

- **Location**:
  - `docs/agentic-workflow-schema-routing-contract.md`
- **Description**: Create the Phase 60 contract with sections for schema
  definitions, schema refs, schema hashes, output projections, parse failure
  taxonomy, edge predicate validation, downstream context mappings, validation
  reports, and later-phase handoffs.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Links back to the roadmap and Phase 58/59 contracts.
  - States Phase 60 is not the runtime engine.
  - Defines the MVP JSON Schema subset.
  - Defines fail-closed handling for unsupported schema keywords.
  - Defines safe validation-report fields.
- **Validation**:
  - Proofread the document.
  - Confirm it does not claim runtime workflow execution exists.

### Task 1.2: Inventory current response-format schemas

- **Location**:
  - `docs/agentic-workflow-schema-routing-contract.md`
  - `lib/agentic_assistant_platform_ve/chat/planner_decision.ex`
  - `lib/agentic_assistant_platform_ve/chat/recommendation_presentation.ex`
- **Description**: Document the exact current static schema sources and the
  builder refs that will represent them.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Maps `PlannerDecision.response_format/0` to `assistant_turn_plan`.
  - Maps `RecommendationPresentation.response_format/0` to
    `assistant_answer`.
  - Records that current bespoke semantic validators remain in place.
  - Records which output fields are routeable in Phase 60.
- **Validation**:
  - Compare documented schema fields against the source modules.

### Task 1.3: Extend validation issue taxonomy for schema routing

- **Location**:
  - `docs/agentic-workflow-schema-routing-contract.md`
  - `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
- **Description**: Add stable issue codes for schema and routing errors.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Adds or documents codes such as `invalid_schema_definition`,
    `unsupported_schema_keyword`, `schema_hash_mismatch`,
    `invalid_output_projection`, `unknown_predicate_path`,
    `invalid_predicate_operator`, `invalid_predicate_value`,
    `invalid_context_mapping`, `schema_parse_failure`,
    `schema_ref_conflict`, `schema_ref_not_found`, and
    `unsafe_schema_metadata`.
  - Each code has a safe message pattern.
  - Existing Phase 58 codes remain stable.
- **Validation**:
  - JSON schema validates with `jq`.
  - Existing validation-report fixture remains valid or is updated.

## Sprint 2: JSON Schema Validator Spike

**Goal**: Prove the selected Elixir validator supports the required Draft
2020-12 subset and wrap it behind a local interface.

**Commit**: `feat: add workflow schema validator wrapper`

**Demo/Validation**:

- The project can validate a decoded JSON value against the planner and
  final-answer schemas through a local wrapper.
- Unsupported or unsafe schema keywords fail closed.
- No workflow artifacts leak raw prompt or response data in errors.

### Task 2.1: Validate the `jsv` dependency choice

- **Location**:
  - `mix.exs`
  - `mix.lock`
  - `docs/agentic-workflow-schema-routing-contract.md`
- **Description**: Use current `jsv` docs to verify Draft 2020-12 support,
  validation API shape, and error reporting. Add the dependency only if it
  supports the MVP subset cleanly.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Records why `jsv` was accepted or rejected.
  - If accepted, adds a conservative dependency such as `{:jsv, "~> 0.20"}`.
  - Confirms `JSV.build/2`, `JSV.validate/3`, and `JSV.normalize_error/1`
    can support the local `SchemaValidator` wrapper.
  - Confirms Draft 2020-12 is used through explicit `$schema` or the documented
    default meta-schema.
  - Confirms validation errors can be transformed into bounded, safe
    validation-report issues without rejected raw payload values.
  - Confirms unsupported workflow schema keywords can be rejected before or
    during build instead of silently accepted.
  - If rejected, stops Phase 60 and updates this plan with a better validator
    choice before implementation continues.
  - Does not introduce more than one schema validator dependency.
- **Validation**:
  - `mix deps.get`
  - `mix compile --warnings-as-errors`

### Task 2.2: Add `SchemaValidator`

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/schema_validator.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/schema_validator_test.exs`
- **Description**: Add a local wrapper for schema compilation and value
  validation so the rest of the app is insulated from dependency details.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Exposes functions for validating schema definitions and validating decoded
    values.
  - Accepts only the MVP keyword subset unless explicitly extended.
  - Returns safe structured errors with JSON Pointer paths and issue codes.
  - Handles invalid JSON, provider refusal, incomplete output, invalid root,
    invalid shape, enum mismatch, type mismatch, missing required fields, and
    additionalProperties violations.
- **Validation**:
  - Focused tests for valid and invalid planner/final-answer payloads.
  - Focused tests proving unsafe error payloads are not returned.

### Task 2.3: Add canonical schema hashing

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/schema_definition.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/schema_definition_test.exs`
- **Description**: Define canonical JSON encoding and SHA-256 hash generation
  for workflow-owned schema definitions.
- **Dependencies**: Task 2.2.
- **Acceptance Criteria**:
  - Hashes are deterministic across map key ordering.
  - Hashes are computed over safe schema definition content only.
  - Placeholder Phase 58 hashes can be detected and reported.
  - Schema names, versions, and refs are normalized consistently.
- **Validation**:
  - Unit tests for canonical ordering and hash stability.
  - Unit tests for placeholder hash detection.

## Sprint 3: Workflow-Owned Schema Definitions

**Goal**: Represent custom JSON schemas inside the source bundle and compiled
workflow contract without adding a premature global schema table.

**Commit**: `feat: model workflow schema definitions`

**Demo/Validation**:

- The current source-bundle fixture includes schema definitions or schema
  definition refs sufficient to validate planner and final-answer agents.
- Workflow versions can persist safe schema metadata and computed hashes.
- Unsafe schema metadata is rejected before persistence.

### Task 3.1: Extend source-bundle and compiled schemas

- **Location**:
  - `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
  - `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
  - `docs/agentic-workflow-schema-routing-contract.md`
- **Description**: Add contract fields for workflow-owned schema definitions,
  schema refs, schema versions, schema hashes, output projections, routeable
  fields, and safe audit projections.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - `json` agents require a schema ref that resolves to a workflow schema
    definition or approved app-managed schema source.
  - Schema definitions include name, version, source, dialect, strict flag,
    hash, schema body, routeable fields, and safe output projection.
  - Prompt bodies remain absent.
  - Schema bodies are bounded and safe metadata only.
- **Validation**:
  - `jq` validates changed JSON files.
  - Fixtures are updated to the new contract.

### Task 3.2: Add schema registry adapters

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/schema_registry.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/schema_definition_test.exs`
- **Description**: Add a registry for approved app-managed schemas and
  workflow-owned schema definitions.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Exposes app-managed definitions for `assistant_turn_plan` and
    `assistant_answer` using the current response-format modules.
  - Normalizes OpenAI-style `%{"type" => "json_schema", "json_schema" => ...}`
    envelopes into builder schema definitions.
  - Does not expose prompt bodies or raw messages.
  - Allows later workflow-owned custom schema definitions to be validated
    without app code changes.
- **Validation**:
  - Tests assert extracted names, strict flags, fields, required fields, enums,
    and hashes.

### Task 3.3: Persist schema metadata on workflow versions

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/workflow_version.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/artifact_safety.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
- **Description**: Validate and persist computed schema refs and hashes in
  `schema_refs` when creating workflow versions.
- **Dependencies**: Task 3.2.
- **Acceptance Criteria**:
  - Valid schema refs are persisted as safe metadata.
  - Missing schema refs make the version invalid or return a validation error,
    depending on the API path.
  - Unsafe schema metadata is rejected.
  - Existing Phase 59 version creation behavior remains compatible.
- **Validation**:
  - Focused persistence tests for valid, invalid, missing, and unsafe schema
    refs.
  - Existing `agentic_workflows_test.exs` continues to pass.

## Sprint 4: Schema-Aware Edge Predicate Validation

**Goal**: Validate conditional routing expressions against producer schema
fields before a workflow version can be considered valid.

**Commit**: `feat: validate workflow edge predicates`

**Demo/Validation**:

- Predicates referencing `turn_action` validate against the planner schema.
- Unknown paths, invalid operators, and impossible values produce structured
  validation errors.
- The current compiled example remains a valid routing contract.

### Task 4.1: Add edge predicate parser and normalizer

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/edge_predicate.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/edge_predicate_test.exs`
- **Description**: Normalize compiled workflow condition objects into a safe
  internal predicate representation.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Supports `eq`, `neq`, `in`, `not_in`, `gt`, `gte`, `lt`, `lte`, `exists`,
    and boolean `all`/`any`.
  - Rejects arbitrary expression strings and executable code.
  - Preserves edge IDs and JSON Pointer paths for validation reports.
  - Handles workflow-state predicates separately from JSON-agent output
    predicates.
- **Validation**:
  - Unit tests for accepted and rejected predicate shapes.

### Task 4.2: Validate predicate paths against schema definitions

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/edge_predicate.ex`
  - `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/edge_predicate_test.exs`
- **Description**: Resolve paths like
  `planner_initial.output.turn_action` to the producing agent node, its schema
  definition, and the target field.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Unknown node IDs fail with `unknown_predicate_path`.
  - Unknown schema fields fail with `unknown_predicate_path`.
  - Operator/type mismatches fail with `invalid_predicate_operator`.
  - Values outside enum/const constraints fail with
    `invalid_predicate_value`.
  - Routeable fields are enforced if the schema definition declares them.
- **Validation**:
  - Tests cover `turn_action` success, unknown field, invalid enum value,
    invalid operator for string fields, and workflow-state paths.

### Task 4.3: Update fixtures for schema-driven routing

- **Location**:
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`
- **Description**: Update the current workflow fixtures so schema refs,
  routeable fields, and edge predicates are aligned.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Planner `turn_action` predicates reference the planner schema.
  - Final-answer schema binding is present.
  - Validation report shows success for the canonical fixture.
  - Example invalid reports cover missing schema ref and invalid predicate
    value without raw payloads.
- **Validation**:
  - `jq` validates all changed fixture files.
  - Focused tests load and validate the fixture files.

## Sprint 5: Downstream Context Mapping Validation

**Goal**: Ensure fields produced by one node can be safely consumed by
downstream agents or operations.

**Commit**: `feat: validate workflow context mappings`

**Demo/Validation**:

- The planner output fields consumed by tool selection and final answer are
  explicit and validated.
- Missing, incompatible, or unsafe downstream mappings are reported before
  activation.
- No prompt or transcript content is exposed through mappings.

### Task 5.1: Define context mapping contract

- **Location**:
  - `docs/agentic-workflow-schema-routing-contract.md`
  - `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
  - `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- **Description**: Define safe producer-to-consumer mappings for schema fields,
  workflow state fields, context-policy outputs, and operation outputs.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Mappings declare producer node/path, consumer node/input name, expected
    type, required flag, and safe audit projection.
  - Consumer mappings cannot grant authorization or tool permissions.
  - Mappings cannot pass raw prompts, raw messages, raw provider payloads, raw
    tool payloads, credentials, tokens, or hidden reasoning.
- **Validation**:
  - Proofread contract and JSON schema changes.
  - `jq` validates changed schema files.

### Task 5.2: Add `ContextMapping` validator

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/context_mapping.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- **Description**: Validate mappings against schema definitions and node
  contracts.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Producer paths must exist.
  - Required mappings must be satisfiable.
  - Type mismatches are rejected.
  - Unsafe fields or names are rejected.
  - Errors include safe locations and issue codes.
- **Validation**:
  - Tests cover valid mapping, unknown producer path, type mismatch, missing
    required mapping, and unsafe mapping metadata.

### Task 5.3: Add current workflow mapping examples

- **Location**:
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- **Description**: Express the current planner output consumption as mapping
  examples.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - `tool_objective`, `normalized_query`, `evidence_gap`, and `turn_action`
    are mapped where relevant.
  - Final-answer context receives only safe planner and tool evidence
    projections.
  - No customer transcript or raw prompt content appears in mapping examples.
- **Validation**:
  - Fixture validation tests pass.
  - Manual review confirms no unsafe fields.

## Sprint 6: Source Bundle Validation API

**Goal**: Provide a context-level API that validates source bundles and returns
safe reports that later admin UI and compiler phases can reuse.

**Commit**: `feat: validate agentic workflow source bundles`

**Demo/Validation**:

- Calling the new validation API against the canonical source bundle returns a
  valid report with computed schema hashes.
- Invalid source bundles return safe structured reports and can be persisted as
  invalid workflow versions.
- Current runtime behavior remains unchanged.

### Task 6.1: Add validation report builder

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/validation_report.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- **Description**: Build validation reports that conform to the Phase 58/60
  validation-report schema.
- **Dependencies**: Sprints 3 to 5.
- **Acceptance Criteria**:
  - Reports include valid flag, summary counts, errors, warnings, and infos.
  - Issues include stable code, severity, phase, location, safe message, hint,
    and blocking flag.
  - Reports are deterministic enough for tests.
- **Validation**:
  - Unit tests for report shape and deterministic counts.

### Task 6.2: Add source bundle validator

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
- **Description**: Validate Mermaid/source metadata, schema refs, schema
  definitions, compiled nodes, edge predicates, context mappings, output
  projections, and safe artifact constraints.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Validates the canonical `planned_tool_answer` fixture.
  - Detects missing schema refs.
  - Detects invalid edge predicates.
  - Detects invalid context mappings.
  - Detects unsafe schema metadata.
  - Does not execute workflow nodes or call LLM providers.
- **Validation**:
  - Focused tests for valid and invalid source bundles.

### Task 6.3: Integrate validation with workflow-version creation

- **Location**:
  - `lib/agentic_assistant_platform_ve/agentic_workflows.ex`
  - `test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
- **Description**: Add an explicit context API for validating and creating a
  workflow version from a source bundle. Keep the existing low-level
  `create_version/3` compatible for tests and internal callers unless it is
  clearly unsafe.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Valid source bundles create `valid` versions with computed schema refs and
    validation reports.
  - Invalid source bundles can persist `invalid` versions with safe validation
    reports when requested.
  - Activation still requires `validation_status = 'valid'`.
  - Cross-owner rules from Phase 59 remain enforced inside the context.
- **Validation**:
  - Focused persistence tests for tenant and organization owners.
  - Existing activation tests still pass.

## Sprint 7: Current Workflow Parity Fixtures And Handoff

**Goal**: Finish Phase 60 with canonical fixtures, docs, and validation gates
that unblock Phase 61 runtime compiler planning.

**Commit**: `docs: complete phase 60 schema routing handoff`

**Demo/Validation**:

- The current storefront source bundle validates as schema-routable.
- Invalid examples demonstrate parse/refusal/incomplete/invalid JSON/invalid
  shape/missing required field handling.
- Phase 61 has a clear handoff for executable compiled workflow runtime.

### Task 7.1: Add schema failure examples

- **Location**:
  - `test/agentic_assistant_platform_ve/agentic_workflows/schema_validator_test.exs`
  - `docs/agentic-workflow-schema-routing-contract.md`
- **Description**: Cover the failure categories required by the roadmap.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Tests cover parse failure.
  - Tests cover provider refusal metadata.
  - Tests cover incomplete response metadata.
  - Tests cover invalid JSON root.
  - Tests cover invalid shape.
  - Tests cover missing required fields.
  - Tests cover enum mismatch for `turn_action`.
- **Validation**:
  - Focused test file passes.

### Task 7.2: Update roadmap and agent context

- **Location**:
  - `docs/plans/agentic-workflow-builder-roadmap.md`
  - `docs/agent-context.md`
- **Description**: After implementation and validation, mark Phase 60 complete
  and add the new schema-routing contract to the active doc map if useful.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Roadmap completed output accurately lists Phase 60 artifacts.
  - Deferred items remain assigned to Phase 61 and later phases.
  - Agent context links the new contract without bloating the default docs map.
- **Validation**:
  - Proofread changed docs.
  - `git diff --check`.

### Task 7.3: Run final validation gates

- **Location**:
  - Whole project
- **Description**: Run focused tests first, then the project precommit gate.
- **Dependencies**: Task 7.2.
- **Acceptance Criteria**:
  - Focused schema routing tests pass.
  - Existing AgenticWorkflows tests pass.
  - `mix precommit` passes or any environment limitation is documented.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/schema_definition_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/schema_validator_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/edge_predicate_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/source_bundle_validator_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows/schema_routing_persistence_test.exs`
  - `mix test test/agentic_assistant_platform_ve/agentic_workflows_test.exs`
  - `mix precommit`

## Testing Strategy

- Start with pure unit tests for schema normalization, canonical hashing,
  validator error mapping, edge predicate validation, context mapping
  validation, and validation-report generation.
- Add fixture tests that load the canonical `planned_tool_answer` Mermaid,
  sidecar JSON, compiled JSON example, and validation report example.
- Add persistence tests for tenant-owned and organization-owned workflow
  versions to prove schema metadata remains owner-scoped and artifact-safe.
- Keep current runtime tests passing to prove Phase 60 does not change
  `planned_tool_answer` behavior.
- Run focused tests first, then `mix precommit` after implementation.
- Browser QA is not applicable unless implementation unexpectedly changes
  LiveView, templates, JS, CSS, widget behavior, or admin routes.

## Potential Risks And Gotchas

- **Validator dependency mismatch**: If `jsv` does not produce useful errors or
  lacks required Draft 2020-12 behavior, do not proceed with a partial custom
  validator. Update this plan with the chosen alternative first.
- **Silent unsupported keywords**: A validator may ignore unknown keywords.
  Phase 60 must explicitly reject unsupported schema keywords in
  workflow-owned schemas.
- **Overbuilding schema storage**: A global schema library or schema table may
  be useful later, but Phase 60 should prefer workflow-version artifacts unless
  implementation proves duplication or lifecycle requirements demand tables.
- **Breaking current runtime behavior**: The current planner and final-answer
  modules already include semantic validation beyond JSON Schema. Keep those
  validators in place until Phase 61 or Phase 67 proves runtime parity.
- **Unsafe validation reports**: Error objects from libraries may include
  rejected values. Always sanitize and bound errors before persistence or UI
  handoff.
- **Predicate paths becoming authorization**: Predicate outputs can route
  workflow control flow only. They must not grant private data access, tool
  grants, or side effects.
- **Schema hashes changing unexpectedly**: Use canonical JSON hashing and add
  tests so insignificant map ordering changes do not create false workflow
  version differences.

## Rollback Plan

- Dependency rollback: remove the validator dependency from `mix.exs`, run
  `mix deps.unlock <package>`, and remove wrapper code if the dependency spike
  fails before later sprints depend on it.
- Schema contract rollback: revert Phase 60 JSON schema and fixture changes
  before runtime phases depend on them.
- Persistence rollback: if validation integration causes create-version
  regressions, keep the Phase 59 `create_version/3` API compatible and revert
  only the new validate-and-create entry point.
- Runtime rollback is not applicable because Phase 60 must not wire compiled
  workflow execution into chat runtime.

## Phase 61 Handoff

Phase 61 can begin only after Phase 60 proves:

- workflow-owned JSON schema definitions can be normalized and hashed
- JSON-agent outputs can be validated through a local wrapper
- schema refs are present and safe on workflow versions
- edge predicates are schema-aware and fail closed
- downstream context mappings are explicit and validated
- validation reports are safe and stable enough for admin UI, APIs, and runtime
  compiler diagnostics
- current `planned_tool_answer` behavior remains unchanged
