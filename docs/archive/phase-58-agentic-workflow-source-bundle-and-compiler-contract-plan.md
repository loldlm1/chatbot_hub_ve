# Plan: Phase 58 Agentic Workflow Source Bundle And Compiler Contract

**Generated**: 2026-07-01
**Estimated Complexity**: High / Architecture Contract, Schema Design, And
Workflow Compiler Specification
**Status**: Completed 2026-07-01
**Roadmap Link**:
`docs/plans/agentic-workflow-builder-roadmap.md`

## Overview

Phase 58 formalizes the source-bundle and compiler contract for the Agentic
Workflow Builder. It turns the Phase 57 architecture contract and example
fixtures into precise documentation, JSON Schemas, canonical example fixtures,
and validation-report examples that later persistence, schema-routing, runtime,
admin UI, simulation, and eval phases can implement without re-litigating the
core contract.

This phase is intentionally docs, schema, and fixture only. It must not add the
Elixir compiler, database migrations, runtime execution, LiveView builder UI, or
activation logic. The output should be strong enough that future phases can
implement against stable source-bundle, compiled-workflow, and validation-error
contracts.

The key architectural rule is:

- The sidecar JSON is authoritative for execution metadata.
- Mermaid is the human-readable topology and audit surface.
- Mermaid labels must make the authoritative execution clear enough for humans,
  reviewers, and future admin UX.
- If a Mermaid label includes recognizable execution metadata that contradicts
  the sidecar, the compiler contract must classify that as a validation error.

Each sprint must be completed, validated, and committed before starting the
next sprint.

## Accepted Decisions

- Phase 58 remains docs/schema/fixture only. Later phases own implementation.
- JSON Schema contract files should use JSON Schema Draft 2020-12.
- Mermaid support should leave room for future layouts, but Phase 58 validation
  examples focus on the current `planned_tool_answer` storefront workflow.
- Sidecar JSON is authoritative for execution metadata.
- Mermaid is topology/readability, but visual labels must clearly mirror safe
  execution metadata to avoid human ambiguity.
- Phase 58 should define broad future support while validating only the current
  `planned_tool_answer` shape for MVP.
- Prompt, schema, and tool-grant hashes remain placeholders in Phase 58
  fixtures. Deterministic hash computation belongs to a later implementation
  phase.
- Validation error taxonomy should serve both future admin UI and API clients:
  stable machine-readable codes, severities, locations, and safe messages.
- Import/export bundle packaging is deferred to the admin builder phase. Phase
  58 only defines file naming and source-bundle membership.
- Validation for this phase uses local docs and fixture checks only.
- The most efficient Codex-facing structure is a new focused contract document,
  not folding all details into the existing Phase 57 contract.

## Phase 57 Inputs

Read these before executing Phase 58:

- `AGENTS.md`
- `docs/agent-context.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`
- `docs/agentic-workflow-builder-contract.md`
- `docs/agentic-workflow-builder-open-source-patterns.md`
- `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`

Current runtime references for parity checks:

- `lib/agentic_assistant_platform_ve/chat/workflow.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/planned_workflow.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/workflow_state.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/planner_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/runtime/final_answer_phase.ex`
- `lib/agentic_assistant_platform_ve/chat/planner_decision.ex`
- `lib/agentic_assistant_platform_ve/chat/recommendation_presentation.ex`
- `lib/agentic_assistant_platform_ve/chat/prompts/contracts.ex`
- `lib/agentic_assistant_platform_ve/llm/tools.ex`

Standards and syntax references:

- JSON Schema official specification page for Draft 2020-12.
- Mermaid official flowchart syntax documentation.

## Planned Outputs

Phase 58 should create or update:

- `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`
- `docs/agent-context.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`, only if Phase 58 discovers
  a phase-boundary issue

## Non-Goals

- No Elixir compiler implementation.
- No Mix task implementation.
- No database migrations or Ecto schemas.
- No persisted workflow, workflow version, or assignment tables.
- No runtime execution of compiled workflows.
- No admin LiveView builder UI.
- No prompt-body editing surface.
- No prompt-body storage design beyond safe refs, versions, and placeholders.
- No side-effecting tools.
- No activation, rollout, rollback, or eval enforcement logic.
- No bundled import/export package format beyond naming and membership rules.
- No storage of raw prompts, raw customer messages, raw provider payloads, raw
  tool payloads, credentials, token digests, authorization headers, or hidden
  reasoning in examples, contracts, validation reports, or audit projections.

## Sprint 1: Contract Shell And Source-Bundle Boundary

**Goal**: Create the focused Phase 58 contract document and lock the source of
truth boundary before expanding schemas.

**Commit**: `docs: define phase 58 source bundle contract`

**Demo/Validation**:

- A reviewer can explain what lives in Mermaid, what lives in sidecar JSON, and
  what the compiled workflow JSON represents.
- The document clearly states that the sidecar is authoritative for execution.
- Mermaid is described as human-readable topology and safe audit context.
- No implementation work is introduced.

### Task 1.1: Create the focused contract document

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Create the Phase 58 contract shell with sections for source
  bundle, Mermaid subset, sidecar JSON, compiled workflow JSON, validation
  report, round-trip behavior, local validation, and later-phase handoffs.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Links back to the Phase 57 contract and roadmap.
  - States that Phase 58 is docs/schema/fixture only.
  - States sidecar JSON is authoritative for execution metadata.
  - States Mermaid labels must mirror safe execution metadata clearly.
  - States compiled workflow JSON is the future backend execution artifact.
- **Validation**:
  - Proofread the document.
  - Confirm it does not claim that runtime execution exists.

### Task 1.2: Define source-bundle membership and file naming

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Define the source-bundle files and naming rules used by
  future Codex tasks, implementation plans, and admin import/export flows.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Defines Mermaid source path:
    `docs/diagrams/agentic-workflow-builder/<workflow_key>.mmd`.
  - Defines sidecar JSON path:
    `docs/fixtures/agentic-workflow-builder/<workflow_key>.sidecar.json`.
  - Defines compiled example path:
    `docs/fixtures/agentic-workflow-builder/<workflow_key>.compiled.example.json`.
  - Defines validation report example path:
    `docs/fixtures/agentic-workflow-builder/<workflow_key>.validation-report.example.json`.
  - States packaging format is deferred to the admin builder phase.
- **Validation**:
  - Verify the current `planned_tool_answer` paths follow the naming rules.

### Task 1.3: Record resolved decisions and deferred decisions

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Add an explicit decisions section so future agents do not
  reopen settled choices or accidentally implement deferred work.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Records JSON Schema Draft 2020-12 as the schema dialect.
  - Records placeholder hashes for Phase 58 fixtures.
  - Records that only current workflow examples need full validation now.
  - Records that custom topology support is a contract target, not an immediate
    runtime capability.
  - Records that import/export packaging is deferred.
- **Validation**:
  - Compare decisions against this Phase 58 plan and the roadmap.

## Sprint 2: Mermaid Subset And Visual Consistency Rules

**Goal**: Define a broad but controlled Mermaid flowchart subset that supports
future layouts while preventing human ambiguity in audit and review.

**Commit**: `docs: specify workflow mermaid subset`

**Demo/Validation**:

- A reviewer can tell which Mermaid syntax is allowed, reserved, display-only,
  or rejected.
- The current `planned_tool_answer.mmd` fixture conforms to the contract.
- Mermaid remains readable while sidecar JSON remains authoritative.

### Task 2.1: Define allowed flowchart syntax

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
  - `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- **Description**: Specify supported Mermaid flowchart syntax for Phase 58.
  Keep the subset broad enough for future layouts without accepting syntax that
  implies executable behavior outside the sidecar.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - Allows `flowchart` or `graph`.
  - Allows orientations `TD`, `TB`, and `LR`; documents `BT` and `RL` as
    render-only candidates requiring explicit future approval.
  - Allows stable node IDs.
  - Allows readable node labels.
  - Allows directed edges with labels.
  - Allows common semantic node shapes for agents, operations, terminals,
    decisions, context/policy nodes, and future approval gates.
  - Documents subgraphs as display grouping only unless sidecar later defines a
    semantic group.
  - Rejects or marks display-only any Mermaid feature that would imply
    execution, styling policy, browser callbacks, remote links, or hidden
    metadata.
- **Validation**:
  - Manually review `planned_tool_answer.mmd` against the allowed subset.
  - If local `mmdc` is installed, run a render check; otherwise record that it
    was not available.

### Task 2.2: Define visual-label consistency rules

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
  - `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- **Description**: Define what Mermaid labels must show so humans can audit the
  graph without treating labels as execution source.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Agent labels show safe summaries of custom name, type, schema ref, prompt
    ref, stage when applicable, and tool grant when applicable.
  - Operation labels show operation type, policy ref, grant ref, and loop cap
    when applicable.
  - Terminal labels show terminal type.
  - Edge labels show safe predicates or transition reasons.
  - The contract states sidecar wins for execution metadata.
  - The contract states recognizable contradictions between Mermaid labels and
    sidecar metadata are validation errors.
- **Validation**:
  - Review the current Mermaid labels against the sidecar and compiled example.

### Task 2.3: Document graph normalization expectations

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Define how future compiler implementations should normalize
  Mermaid for hashing, diffing, and regenerated graph output.
- **Dependencies**: Tasks 2.1 and 2.2.
- **Acceptance Criteria**:
  - Defines stable node ID extraction.
  - Defines stable edge ID derivation or sidecar edge ID authority.
  - Defines label normalization at a conceptual level.
  - Defines that styling and layout changes do not affect execution hash unless
    later explicitly promoted into sidecar metadata.
  - Defines that generated Mermaid should be derivable from compiled workflow
    JSON plus safe sidecar metadata.
- **Validation**:
  - Proofread for consistency with Phase 57 stable ID rules.

## Sprint 3: Sidecar JSON Schema Contract

**Goal**: Formalize the authoritative sidecar JSON metadata contract using JSON
Schema Draft 2020-12.

**Commit**: `docs: add workflow sidecar schema contract`

**Demo/Validation**:

- A future implementer can validate sidecar structure before writing compiler
  logic.
- The current `planned_tool_answer.sidecar.json` matches the documented shape.
- Sensitive payloads remain excluded.

### Task 3.1: Create the sidecar JSON Schema file

- **Location**:
  - `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- **Description**: Add a Draft 2020-12 JSON Schema for the sidecar metadata.
- **Dependencies**: Sprints 1 and 2.
- **Acceptance Criteria**:
  - Uses `$schema` with the Draft 2020-12 meta-schema URI.
  - Defines top-level workflow metadata.
  - Defines source metadata and runtime reference paths.
  - Defines agents with mandatory `id`, `custom_name`, and `type`.
  - Restricts agent `type` to `text`, `json`, and `tools`.
  - Requires schema refs for `json` agents.
  - Requires tool grant refs for `tools` agents.
  - Defines operations with allowlisted operation types.
  - Defines tool grants with side-effect class and approval flags.
  - Defines policies for context, loop limits, retry, audit, and eval gate.
  - Defines edge predicate metadata and workflow-state references.
  - Uses placeholder hash fields without requiring deterministic values.
- **Validation**:
  - Run `jq . docs/schemas/agentic-workflow-builder/sidecar.schema.json`.
  - Review schema for accidental sensitive-field allowance.

### Task 3.2: Update the sidecar fixture to reference the schema

- **Location**:
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- **Description**: Update the current sidecar fixture to reference the new
  schema and align with any field names or required metadata formalized in
  Task 3.1.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Uses the new local schema `$schema` URL or path convention documented in
    the contract.
  - Preserves the current `planned_tool_answer` workflow mapping.
  - Keeps prompt, schema, and tool-grant hashes as placeholders.
  - Does not introduce prompt bodies or raw runtime payloads.
  - Keeps owner support for tenant and organization modes.
- **Validation**:
  - Run `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`.
  - Review against `docs/agentic-workflow-builder-contract.md`.

### Task 3.3: Define sidecar security and visibility rules

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
  - `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- **Description**: Make browser-safe, audit-safe, and private fields explicit.
- **Dependencies**: Tasks 3.1 and 3.2.
- **Acceptance Criteria**:
  - Lists fields safe for admin UI preview.
  - Lists fields safe for audit and trace projection.
  - Lists forbidden data classes.
  - States prompt refs are metadata only.
  - States tool grants are permissions metadata only and do not authorize
    execution without backend validation.
- **Validation**:
  - Search changed files for sensitive terms and verify matches are only policy
    wording or deny-list examples.

## Sprint 4: Compiled Workflow JSON Schema Contract

**Goal**: Formalize the compiled workflow JSON shape that later runtime phases
will execute, without implementing execution in Phase 58.

**Commit**: `docs: add compiled workflow schema contract`

**Demo/Validation**:

- A future runtime implementer can identify start node, terminal nodes, agent
  nodes, operation nodes, edge conditions, loop caps, and audit projection.
- The compiled example is canonical as a contract fixture, while still not a
  runtime artifact.

### Task 4.1: Create the compiled workflow JSON Schema file

- **Location**:
  - `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- **Description**: Add a Draft 2020-12 JSON Schema for the compiled workflow
  artifact.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Uses Draft 2020-12.
  - Defines compiler metadata and compiler version fields.
  - Defines workflow version metadata.
  - Defines source manifest and source hash placeholders.
  - Defines execution metadata, start node, terminal nodes, and hard limits.
  - Defines node kinds: `agent`, `operation`, and `terminal`.
  - Defines agent node fields for agent ref, type, schema ref, stage, and tool
    grant refs.
  - Defines operation node fields for operation type, policy ref, grant ref,
    and side-effect class.
  - Defines terminal node fields.
  - Defines edge fields and condition expression shape.
  - Defines audit projection include/exclude lists.
  - Requires loop caps for cyclic paths.
- **Validation**:
  - Run `jq . docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`.
  - Review edge condition examples for readability and machine parsing.

### Task 4.2: Canonicalize the compiled example fixture

- **Location**:
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- **Description**: Align the current compiled example with the compiled schema
  and make its non-runtime status explicit.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - References the new compiled workflow schema.
  - Preserves `not_runtime_artifact: true` or equivalent warning.
  - Keeps `compiled_by` as a Phase 58 placeholder.
  - Includes source manifest entries pointing to Mermaid and sidecar files.
  - Includes placeholder hash fields where future phases will compute hashes.
  - Preserves node and edge IDs from the current workflow fixture.
  - Preserves max LLM attempts, default tool rounds, max tool rounds, and max
    planner attempts from the current runtime mapping.
  - Does not include raw prompts, raw messages, provider payloads, tool payloads,
    credentials, token digests, or hidden reasoning.
- **Validation**:
  - Run `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`.
  - Compare node and edge IDs with the Mermaid fixture.

### Task 4.3: Define condition expression limits

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
  - `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- **Description**: Define the first safe predicate language for compiled edge
  conditions.
- **Dependencies**: Tasks 4.1 and 4.2.
- **Acceptance Criteria**:
  - Supports `eq`, `neq`, `in`, `not_in`, `gt`, `gte`, `lt`, `lte`, `exists`,
    `missing`, `all`, and `any`.
  - Restricts paths to known node outputs, validation outputs, tool-call status,
    and workflow-state fields.
  - Requires schema-field validation before routing on `json` agent outputs.
  - Requires server-owned workflow-state fields to be distinguished from
    model-owned output fields.
  - Rejects arbitrary code, regex execution, dynamic expressions, and provider
    payload paths.
- **Validation**:
  - Review current edge conditions against the predicate limits.

## Sprint 5: Validation Report Schema And Error Taxonomy

**Goal**: Define stable validation error categories and a report shape that
future admin UI and API clients can consume safely.

**Commit**: `docs: define workflow compiler validation taxonomy`

**Demo/Validation**:

- A future API can return validation reports with stable error codes.
- A future admin UI can highlight whole-workflow, Mermaid, sidecar, node, edge,
  schema, prompt, tool grant, and policy errors.
- The example report demonstrates success and failure locations without
  sensitive payloads.

### Task 5.1: Define validation taxonomy in the contract document

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Add a validation taxonomy section explaining categories,
  stable codes, severities, locations, and safe human messages.
- **Dependencies**: Sprints 2 through 4.
- **Acceptance Criteria**:
  - Defines taxonomy as stable machine-readable compiler/validator categories.
  - Defines severities: `error`, `warning`, and `info`.
  - Defines validation phases: `parse`, `source_bundle`, `schema`,
    `topology`, `compiler`, `security`, and `visibility`.
  - Defines error codes for at least:
    - `invalid_mermaid_syntax`
    - `unsupported_mermaid_feature`
    - `missing_sidecar_node_metadata`
    - `missing_sidecar_edge_metadata`
    - `unknown_node_id`
    - `unknown_edge_endpoint`
    - `invalid_agent_type`
    - `missing_schema_ref`
    - `missing_tool_grant_ref`
    - `unknown_operation_type`
    - `invalid_edge_predicate`
    - `unknown_predicate_path`
    - `missing_loop_cap`
    - `unreachable_terminal`
    - `unsafe_audit_projection`
    - `mermaid_sidecar_metadata_conflict`
  - Recommends designing for both admin UI and API clients.
- **Validation**:
  - Proofread taxonomy for names that are stable and implementation-neutral.

### Task 5.2: Create validation report JSON Schema

- **Location**:
  - `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
- **Description**: Add a Draft 2020-12 JSON Schema for compiler validation
  reports.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Uses Draft 2020-12.
  - Defines top-level `valid`, `errors`, `warnings`, and `infos` fields.
  - Defines issue fields: `code`, `severity`, `phase`, `location`, `message`,
    `hint`, and `blocking`.
  - Defines `location.source` values such as `mermaid`, `sidecar`,
    `compiled`, `schema`, and `workflow`.
  - Defines JSON Pointer paths for sidecar, compiled, and schema errors.
  - Defines optional line and column fields for Mermaid parse errors.
  - Defines optional `node_id`, `edge_id`, `agent_ref`, `schema_ref`,
    `prompt_ref`, `tool_grant_ref`, and `policy_ref`.
  - Ensures messages and hints are safe and do not include raw private payloads.
- **Validation**:
  - Run `jq . docs/schemas/agentic-workflow-builder/validation-report.schema.json`.

### Task 5.3: Add validation report example fixture

- **Location**:
  - `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`
- **Description**: Add an example validation report for the current fixture.
  Include at least one success-oriented report, or a report with representative
  non-blocking warnings if useful.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - References the validation report schema.
  - Uses current `planned_tool_answer` source-bundle paths.
  - Demonstrates stable locations.
  - Demonstrates that placeholder hashes are accepted for Phase 58.
  - Does not include sensitive payloads.
- **Validation**:
  - Run `jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`.

## Sprint 6: Round-Trip, Diff, And Future Handoff Rules

**Goal**: Define how import, compile, render, export membership, and diff should
behave without implementing them.

**Commit**: `docs: document workflow round trip contract`

**Demo/Validation**:

- A future implementer can distinguish source-bundle import from compiled
  execution.
- A future admin UI can show diffs without exposing private content.
- Later phases know which parts are deterministic now and which are deferred.

### Task 6.1: Define import and compile behavior

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Specify how a future compiler should accept Mermaid plus
  sidecar JSON and produce a compiled workflow plus validation report.
- **Dependencies**: Sprints 3 through 5.
- **Acceptance Criteria**:
  - Requires Mermaid and sidecar to be validated together.
  - Requires sidecar execution metadata to be authoritative.
  - Requires validation errors to be returned before compiled execution.
  - Requires unsupported graph features to fail closed.
  - Requires compiled output to include source manifest and placeholder hash
    fields in Phase 58 examples.
- **Validation**:
  - Proofread against the compiler responsibilities in the Phase 57 contract.

### Task 6.2: Define render and round-trip behavior

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Define how future generated Mermaid should be produced from
  compiled workflow JSON and safe sidecar metadata.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Generated Mermaid must show safe execution summaries from authoritative
    metadata.
  - Generated Mermaid must not include prompt bodies or sensitive runtime data.
  - Round-trip output must preserve node IDs, edge IDs, conditions, and policy
    refs through sidecar or compiled JSON.
  - Layout-only Mermaid differences must not change execution semantics.
  - Mermaid label contradictions with sidecar metadata must be validation
    errors, not silently accepted.
- **Validation**:
  - Compare the current Mermaid fixture with the compiled example and identify
    any field mismatch that should become a future validation issue.

### Task 6.3: Define diff behavior

- **Location**:
  - `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- **Description**: Specify which changes future diff views and activation gates
  should detect.
- **Dependencies**: Tasks 6.1 and 6.2.
- **Acceptance Criteria**:
  - Defines graph node diffs.
  - Defines graph edge diffs.
  - Defines schema ref, prompt ref, tool grant, policy, loop cap, timeout,
    token budget, and audit projection diffs.
  - Defines display-only Mermaid diffs separately from execution diffs.
  - Defines forbidden diff content classes.
- **Validation**:
  - Proofread against roadmap Phase 64 and Phase 66 needs.

### Task 6.4: Update agent-facing context docs

- **Location**:
  - `docs/agent-context.md`
  - `docs/plans/agentic-workflow-builder-roadmap.md`, only if needed
- **Description**: Link the new Phase 58 contract and schema outputs from the
  agent context map so future Codex sessions can find them quickly.
- **Dependencies**: Tasks 6.1 through 6.3.
- **Acceptance Criteria**:
  - `docs/agent-context.md` references the Phase 58 contract document and
    schema directory.
  - The roadmap remains unchanged unless Phase 58 changes phase sequencing.
  - If the roadmap is changed, the reason is documented.
- **Validation**:
  - Run `rg -n "agentic-workflow-source-bundle|Phase 58|sidecar.schema|compiled-workflow.schema" docs/agent-context.md docs/plans/agentic-workflow-builder-roadmap.md`.

## Testing Strategy

Phase 58 is docs/schema/fixture only. Use local validation and proofing rather
than Mix tests.

Per sprint:

- Proofread changed Markdown.
- Validate JSON files with `jq`.
- Check references with `test -e` or `rg`.
- If available, render or parse the Mermaid fixture with local Mermaid tooling.
  If unavailable, record that `mmdc` was not installed and do a manual syntax
  review.
- Run `git diff --check`.

Final validation:

```bash
jq . docs/schemas/agentic-workflow-builder/sidecar.schema.json
jq . docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json
jq . docs/schemas/agentic-workflow-builder/validation-report.schema.json
jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json
jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json
jq . docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json
test -e docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd
git diff --check
```

No `mix test` or `mix precommit` is required unless Phase 58 execution adds
Elixir code or changes runtime behavior, which this plan explicitly excludes.

## Potential Risks And Gotchas

- Mermaid can look executable even when it is not. Mitigation: sidecar remains
  authoritative, and Mermaid labels must be checked for contradictions.
- A broad Mermaid subset can weaken compiler determinism. Mitigation: separate
  render-only syntax from execution-affecting metadata and fail closed on
  unsupported features.
- JSON Schemas can become too loose to guide implementation. Mitigation: define
  required fields and enum values for MVP while leaving explicit extension
  points for later phases.
- JSON Schemas can become too strict too early. Mitigation: validate the current
  `planned_tool_answer` fixture fully while marking future topology expansion
  fields as reserved or optional.
- Placeholder hashes may be mistaken for security guarantees. Mitigation:
  clearly label them as placeholders and defer deterministic hash computation to
  implementation phases.
- Validation error messages can leak private data if future implementations
  embed raw failing values. Mitigation: the report schema and contract must
  require safe messages and safe hints only.
- Diff behavior can accidentally expose prompt bodies or raw traces. Mitigation:
  diff only refs, versions, hashes, grants, policies, topology, and safe
  projections.
- Later phases may try to persist source-bundle fields before the contract is
  stable. Mitigation: Phase 59 should start only after Phase 58 validation and
  handoff are complete.

## Rollback Plan

Phase 58 is documentation and fixture focused. Rollback is documentation-only:

- Revert `docs/agentic-workflow-source-bundle-and-compiler-contract.md`.
- Revert files under `docs/schemas/agentic-workflow-builder/`.
- Revert updated workflow-builder fixtures under
  `docs/fixtures/agentic-workflow-builder/`.
- Revert any `docs/agent-context.md` or roadmap link updates made by Phase 58.

No database, runtime, or deployed behavior should change.

## Phase 58 Handoff Criteria

Phase 58 is complete when:

- The focused source-bundle/compiler contract document exists.
- Mermaid subset rules are explicit.
- Sidecar JSON Schema exists and validates as JSON.
- Compiled workflow JSON Schema exists and validates as JSON.
- Validation report JSON Schema exists and validates as JSON.
- The current `planned_tool_answer` sidecar fixture aligns with the sidecar
  schema.
- The current compiled example fixture aligns with the compiled workflow schema
  and is clearly marked as not a runtime artifact.
- A validation report example exists.
- Browser-visible and audit-visible fields are explicitly safe.
- Sensitive data classes are explicitly forbidden.
- Local validation commands have been run or limitations are recorded.
- Future Phase 59, 60, and 61 implementers can rely on the schema names, file
  names, validation taxonomy, and source-bundle boundary.

## Completion Notes

Completed on 2026-07-01.

Created Phase 58 outputs:

- `docs/agentic-workflow-source-bundle-and-compiler-contract.md`
- `docs/schemas/agentic-workflow-builder/sidecar.schema.json`
- `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`
- `docs/schemas/agentic-workflow-builder/validation-report.schema.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

Updated Phase 57 fixtures into Phase 58 canonical examples:

- `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`

Updated handoff docs:

- `docs/agent-context.md`
- `docs/plans/agentic-workflow-builder-roadmap.md`
- `docs/archive/phase-58-agentic-workflow-source-bundle-and-compiler-contract-plan.md`

Sprint commits:

- Plan checkpoint:
  `docs: plan phase 58 workflow contract`
- Sprint 1:
  `docs: define phase 58 source bundle contract`
- Sprint 2:
  `docs: specify workflow mermaid subset`
- Sprint 3:
  `docs: add workflow sidecar schema contract`
- Sprint 4:
  `docs: add compiled workflow schema contract`
- Sprint 5:
  `docs: define workflow compiler validation taxonomy`
- Sprint 6:
  `docs: document workflow round trip contract`

Validation completed during execution:

- Validated all JSON schema and fixture files with `jq`.
- Ran `git diff --check` for each sprint.
- Confirmed current source-bundle paths exist.
- Reviewed sensitive-term matches as deny-list or policy wording only.
- Reviewed the Mermaid fixture manually; local `mmdc` was not installed.

The optional Python `jsonschema` package was not installed, so
fixture-against-schema validation was not run locally. Phase 58 still produced
Draft 2020-12 schemas and JSON-valid fixtures for later implementation-backed
validation.

No Mix tests or `mix precommit` were run because Phase 58 changed docs,
schemas, and fixtures only and added no Elixir code.
