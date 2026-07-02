# Agentic Workflow Source Bundle And Compiler Contract

Generated: 2026-07-01

This document is the Phase 58 contract for the Agentic Workflow Builder source
bundle and compiler boundary. It extends the Phase 57 architecture contract in
`docs/agentic-workflow-builder-contract.md` and follows the roadmap in
`docs/plans/agentic-workflow-builder-roadmap.md`.

Phase 58 is a documentation, schema, and fixture phase only. It does not add an
Elixir compiler, Mix task, database schema, runtime execution path, admin
LiveView builder, activation flow, rollout gate, or eval enforcement. Later
phases should implement those capabilities against the contracts defined here.

## Purpose

The Agentic Workflow Builder source bundle should let platform operators and
future agent engineers describe workflows in a form that is readable,
reviewable, auditable, and eventually compilable into a backend execution
artifact.

The source bundle consists of:

- Mermaid flowchart source for human-readable topology.
- Sidecar JSON metadata for authoritative execution details.

The future compiler accepts Mermaid plus sidecar JSON together and produces:

- compiled workflow JSON
- validation report
- source manifest
- graph and source hashes when deterministic hashing is implemented

The compiled workflow JSON is the future backend execution artifact. Runtime
code must execute compiled workflow JSON only after tenant or organization scope
and assistant surface assignment have been resolved.

## Core Source-Of-Truth Rule

Sidecar JSON is authoritative for execution metadata.

Mermaid is the human-readable topology and safe audit surface. Mermaid labels
must make the authoritative execution clear enough for reviewers, future admin
users, and incident/debugging workflows, but Mermaid labels do not grant tool
permissions, define prompt bodies, authorize operations, or override sidecar
metadata.

If a Mermaid label contains recognizable execution metadata that contradicts
the sidecar, the future compiler must report a validation error. It must not
silently choose one source while leaving the visual graph misleading.

Examples of contradictions that should be errors:

- Mermaid labels an agent as `type: tools`, but sidecar metadata defines the
  same node or agent as `type: json`.
- Mermaid labels a tool grant as `storefront_catalog_read_only`, but sidecar
  metadata grants a different tool set.
- Mermaid labels an edge as `turn_action=final_answer`, but sidecar edge
  metadata routes on a different condition.
- Mermaid labels an operation as `execute_tools`, but sidecar metadata maps the
  node to a different operation type.

## Accepted Phase 58 Decisions

- Use JSON Schema Draft 2020-12 for source-bundle, compiled-workflow, and
  validation-report schema files.
- Keep Phase 58 docs, schemas, and fixtures only.
- Keep prompt, schema, and tool-grant hashes as explicit placeholders until a
  later implementation phase defines deterministic hash computation.
- Define broad future support for custom graph topology, while validating only
  the current `planned_tool_answer` workflow shape for MVP planning.
- Treat Mermaid layout and visual grouping as display concerns unless sidecar
  metadata explicitly promotes a concept to execution semantics.
- Design validation reports for both future admin UI and API clients.
- Defer import/export packaging, such as zip files or bundle manifests, to the
  admin builder phase.
- Use local validation for Phase 58: Markdown proofing, JSON validation with
  `jq`, path checks, optional Mermaid rendering when local tooling is installed,
  and `git diff --check`.

## Source Bundle Membership

A workflow source bundle contains the Mermaid source and sidecar JSON metadata.
The compiled workflow JSON and validation report are generated artifacts or
examples derived from the source bundle, not hand-authored runtime contracts.

For documentation and fixtures, use predictable paths:

| Artifact | Path |
| --- | --- |
| Mermaid source | `docs/diagrams/agentic-workflow-builder/<workflow_key>.mmd` |
| Sidecar JSON | `docs/fixtures/agentic-workflow-builder/<workflow_key>.sidecar.json` |
| Compiled JSON example | `docs/fixtures/agentic-workflow-builder/<workflow_key>.compiled.example.json` |
| Validation report example | `docs/fixtures/agentic-workflow-builder/<workflow_key>.validation-report.example.json` |

The first source bundle is:

- `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`

The first derived examples are:

- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`
- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

Phase 58 does not define a packaged export format. Future admin builder work
may define a directory manifest, zip archive, or API-native export payload, but
that packaging must preserve the source-bundle boundary above.

## Mermaid Flowchart Subset

The builder source bundle uses Mermaid flowcharts for topology, review, and
safe audit context. Mermaid should stay close to the compiled contract, but it
is not the execution source of truth.

### Allowed Baseline Syntax

Phase 58 allows this baseline:

- `flowchart` or `graph`.
- Direction `TD`, `TB`, or `LR`.
- Stable node IDs using lowercase letters, numbers, and underscores.
- Directed edges with `-->`.
- Edge labels with safe predicate summaries, for example
  `turn_action=tool_assessment and rounds_remaining`.
- Node labels with safe execution summaries.
- Common node shapes for semantic readability:
  - `([label])` for start or important terminals.
  - `[label]` for agent nodes.
  - `{{label}}` for backend operations or policies.
  - `{label}` for future explicit decision nodes.
  - `[/label/]` or `[\label\]` only as display variants, not execution
    semantics.
- `subgraph` only for display grouping unless future sidecar metadata defines
  a semantic group.

`BT` and `RL` orientations are render-only candidates for future workflows.
They should not be used in MVP fixtures unless a later phase explicitly accepts
them for authoring.

### Unsupported Or Display-Only Syntax

Future compilers must fail closed or treat the following as display-only unless
sidecar metadata explicitly defines safe semantics:

- Mermaid `click` callbacks or links.
- Remote URLs embedded in Mermaid.
- Inline styling that implies security, state, owner, environment, rollout, or
  execution behavior.
- `classDef`, `style`, and `linkStyle` as execution metadata.
- Comments that carry hidden execution metadata.
- Sequence, state, class, gantt, journey, or other non-flowchart Mermaid
  diagram types.
- Undirected edges or bidirectional arrows as executable transitions.
- Edge syntax that implies unbounded dynamic execution.

Styling may help future visual design, but it must not affect graph hashes,
compiled workflow semantics, tool grants, approval policy, tenant or
organization scope, or audit visibility.

### Visual Label Consistency

Mermaid labels should make safe execution metadata visible enough that a human
reviewer can audit the graph without reading the entire sidecar.

Agent labels should show:

- custom agent name
- agent type: `text`, `json`, or `tools`
- schema ref for `json` agents
- prompt ref names
- stage when the same agent ref appears in multiple stages
- tool grant ref for `tools` agents

Operation labels should show:

- operation type
- policy ref when relevant
- tool grant ref when relevant
- loop or round cap when relevant
- side-effect class when relevant

Terminal labels should show the terminal type. Edge labels should show safe
predicate summaries or transition reasons.

These labels are review aids. If labels and sidecar metadata disagree on a
recognizable execution field, the future compiler must return
`mermaid_sidecar_metadata_conflict`.

### Normalization Expectations

Future compiler implementations should normalize the graph before hashing,
diffing, rendering, or compiling.

Normalization should:

- extract stable node IDs from Mermaid source
- rely on sidecar edge IDs for authoritative edge identity
- derive missing display edge IDs only for validation messages
- normalize whitespace and safe HTML line breaks in labels
- ignore layout-only differences for execution hashes
- ignore styling differences for execution hashes
- preserve source line references when available for validation reports
- require sidecar metadata for execution behavior

Generated Mermaid should be derivable from compiled workflow JSON plus safe
sidecar metadata. Generated Mermaid must not reconstruct prompt bodies, raw
messages, provider payloads, raw tool payloads, credentials, token digests,
authorization headers, or hidden reasoning.

## Sidecar JSON Contract

The sidecar JSON file is the authoritative execution metadata source for a
workflow source bundle. Phase 58 defines the sidecar structure with JSON Schema
Draft 2020-12 at:

- `docs/schemas/agentic-workflow-builder/sidecar.schema.json`

The sidecar owns:

- workflow key, name, description, supported owner scopes, and supported
  assistant surfaces
- Mermaid source reference
- runtime source references for planning and parity review
- agent definitions
- operation definitions
- tool grants
- context, loop, retry, audit, and eval policies
- edge predicate metadata
- placeholder refs and hashes that later phases will make deterministic

### Agent Metadata

Each agent definition must include:

- `id`
- `custom_name`
- `type`
- `prompt_refs`
- `output_projection`

Agent `type` is restricted to:

- `text`
- `json`
- `tools`

`json` agents must include `schema_ref`. `tools` agents must include
`tool_grant_ref`. Prompt refs are metadata only. Prompt bodies do not belong in
the sidecar.

### Operation Metadata

Operations represent backend-owned deterministic or server-authorized work.
They are not agents because they are not LLM attempts.

Allowed Phase 58 operation types are:

- `assemble_context`
- `select_agent_memory`
- `retrieve_context`
- `execute_tools`
- `validate_schema`
- `validate_tool_calls`
- `persist_audit_projection`
- `route_retry_fallback`
- `approval_gate`

Later phases may extend this allowlist only through a contract update and
implementation plan.

### Tool Grant Metadata

Tool grants are permission metadata, not execution authority by themselves.
They must include:

- tool grant ID
- side-effect class
- approval requirement
- tool refs and schema versions
- argument validation policy
- result projection policy

The first MVP grant is read-only storefront catalog access. Future write,
external side-effect, money, admin, or destructive grants require approval and
side-effect plans before implementation.

### Policy Metadata

Sidecar policies define workflow-level ceilings and visibility rules. The MVP
contract includes policies for:

- context and retrieval scope
- AgentMemory visibility
- loop limits
- retry behavior
- safe audit retention
- eval gate requirement

Agent-level overrides may exist in future phases only inside workflow-level
caps.

Phase 66 makes eval gate metadata strict. Source bundles and compiled workflow
artifacts must describe activation evidence with these safe fields:

- `required_before_activation`
- `minimum_scope`
- `suite_ref`
- `runner`
- `baseline_strategy`
- `failure_policy`
- `rollback_policy`
- `stale_report_policy`
- `rollout_gate`
- `kill_switch`

The MVP runner is `deterministic_shadow`, and the first required suite ref is
`workflow_eval.planned_tool_answer.required_v1`. This policy describes
activation evidence only. It must not contain raw prompts, raw customer
messages, raw provider payloads, raw tool arguments, raw tool results,
credentials, token digests, authorization headers, hidden reasoning, or
operator-authored freeform eval text.

Phase 66 validation should use stable issue codes for this policy, including
`invalid_eval_gate_policy`, `unknown_eval_suite_ref`,
`unsupported_eval_runner`, `unsupported_eval_baseline_strategy`,
`unsupported_eval_failure_policy`, `unsupported_eval_rollback_policy`,
`unsupported_eval_stale_report_policy`, `unsupported_rollout_gate_mode`,
`unsafe_rollout_gate_metadata`, `unsafe_kill_switch_metadata`, and
`missing_required_eval_gate`.

### Visibility And Security Rules

Browser-safe preview fields may include:

- workflow key and name
- owner scope modes
- assistant surfaces
- node IDs and edge IDs
- agent custom names and types
- schema ref names and versions
- prompt ref names, versions, and hashes
- tool grant names and side-effect classes
- policy IDs
- loop caps
- safe edge predicate summaries

Audit-safe fields may additionally include selected node ID, selected edge ID,
loop counts, retry labels, route/fallback labels, safe validation status, and
safe terminal status.

The sidecar must not include raw prompt bodies, raw customer messages, raw
provider payloads, raw tool arguments or results, credentials, token digests,
authorization headers, or hidden reasoning. Validation reports must also avoid
embedding raw offending private values in messages or hints.

## Compiled Workflow JSON Contract

Compiled workflow JSON is the future backend execution artifact produced from
the Mermaid plus sidecar source bundle. It is not hand-authored by operators.

Phase 58 defines the compiled shape with JSON Schema Draft 2020-12 at:

- `docs/schemas/agentic-workflow-builder/compiled-workflow.schema.json`

The current example fixture lives at:

- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`

The example fixture is explicitly marked as not a runtime artifact until a
later compiler implementation exists.

### Required Compiled Sections

Compiled workflow JSON must include:

- schema and kind metadata
- compiler metadata
- immutable workflow version metadata
- source manifest with Mermaid and sidecar paths
- graph, sidecar, and compiled hash fields
- execution metadata
- start node
- terminal nodes
- hard workflow limits
- eval gate policy
- nodes
- edges
- audit projection

Phase 58 examples may use placeholder hashes. Later implementation phases must
replace them with deterministic hashing rules before activation or persistence
depends on hashes.

### Node Kinds

Compiled nodes have one of these kinds:

- `agent`
- `operation`
- `terminal`

Agent nodes must include agent ref and agent type. `json` agent nodes should
include schema refs. `tools` agent nodes should include tool grant refs.

Operation nodes must include an operation type and policy ref. Tool execution
operations must include the tool grant ref and side-effect class.

Terminal nodes must include terminal type.

### Edge Conditions

Edges connect compiled node IDs. Edges may be unconditional or may include a
condition expression.

Phase 58 supports a deliberately small predicate language:

- `eq`
- `neq`
- `in`
- `not_in`
- `gt`
- `gte`
- `lt`
- `lte`
- `exists`
- `missing`
- `all`
- `any`

Allowed condition paths must point only to:

- validated `json` agent output fields
- validation status fields
- validated `tools` agent tool-call status
- server-owned workflow-state fields
- safe operation result status fields

The contract distinguishes model-owned output from server-owned state. For
example, `planner_initial.output.turn_action` is model-owned structured output
validated by schema, while `workflow_state.tool_rounds_remaining` is
server-owned runtime state.

Future compilers must reject:

- arbitrary code
- dynamic expressions
- raw provider payload paths
- raw tool payload paths
- regex execution
- prompt-body paths
- customer-message paths
- secret or credential paths
- conditions that route on unvalidated `json` output

Cycles must have explicit caps through workflow hard limits or node/edge policy
metadata. Missing caps should produce `missing_loop_cap`.

### Audit Projection

Compiled audit projection lists safe metadata fields that runtime may persist
or expose in debugging surfaces. It must explicitly exclude sensitive data
classes such as raw prompts, raw messages, raw provider payloads, raw tool
payloads, credentials, and hidden reasoning.

## Validation Report And Error Taxonomy

A validation taxonomy is the stable catalog of machine-readable compiler and
validator issue categories. It prevents future UI and API clients from parsing
human prose to understand what failed.

Phase 58 designs validation reports for both:

- future admin UI, which needs to highlight graph nodes, edges, JSON fields,
  schema refs, prompt refs, tool grants, and policies
- API clients and tests, which need stable codes and structured locations

Validation reports are defined with JSON Schema Draft 2020-12 at:

- `docs/schemas/agentic-workflow-builder/validation-report.schema.json`

The current example report lives at:

- `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`

### Issue Shape

Each issue must include:

- `code`
- `severity`
- `phase`
- `location`
- `message`
- `blocking`

Issues may include a safe `hint`. Messages and hints must be safe for logs,
admin UI, and API responses. They must not echo raw prompts, customer messages,
provider payloads, tool payloads, credentials, token digests, authorization
headers, or hidden reasoning.

### Severities

Allowed severities are:

- `error`: blocks compilation or activation.
- `warning`: should be reviewed, but does not necessarily block compilation.
- `info`: provides safe context about accepted placeholders, normalization, or
  validation scope.

### Validation Phases

Allowed phases are:

- `parse`
- `source_bundle`
- `schema`
- `topology`
- `compiler`
- `security`
- `visibility`

### Stable Issue Codes

Phase 58 defines these initial codes:

| Code | Meaning |
| --- | --- |
| `invalid_mermaid_syntax` | Mermaid could not be parsed as an allowed flowchart. |
| `unsupported_mermaid_feature` | Mermaid uses syntax outside the allowed subset. |
| `missing_sidecar_node_metadata` | Mermaid node has no required sidecar metadata. |
| `missing_sidecar_edge_metadata` | Mermaid edge has no required sidecar metadata. |
| `unknown_node_id` | Metadata references a node ID not present in the source bundle. |
| `unknown_edge_endpoint` | Edge source or target does not resolve to a known node. |
| `invalid_agent_type` | Agent type is not `text`, `json`, or `tools`. |
| `missing_schema_ref` | `json` agent is missing a schema ref. |
| `missing_tool_grant_ref` | `tools` agent or tool operation is missing a tool grant ref. |
| `unknown_operation_type` | Operation node uses a type outside the allowlist. |
| `invalid_edge_predicate` | Edge condition shape is not valid. |
| `unknown_predicate_path` | Edge condition references an unknown output or state path. |
| `missing_loop_cap` | A cycle exists without an explicit workflow or node cap. |
| `unreachable_terminal` | A terminal node cannot be reached from the start node. |
| `unsafe_audit_projection` | Audit projection includes forbidden data. |
| `mermaid_sidecar_metadata_conflict` | Mermaid label contradicts sidecar execution metadata. |
| `placeholder_hash_accepted` | Placeholder hashes are accepted for Phase 58 fixtures only. |
| `source_bundle_valid` | Source bundle passed validation for the stated scope. |

Later phases may add codes, but existing codes should remain stable once
implementation or tests depend on them.

### Location Shape

Locations should identify the smallest useful target:

- whole workflow
- Mermaid source line and column
- sidecar JSON Pointer path
- compiled JSON Pointer path
- schema JSON Pointer path
- node ID
- edge ID
- agent ref
- schema ref
- prompt ref
- tool grant ref
- policy ref

Future UI should use these locations to place validation markers without
exposing private runtime data.

## Import, Compile, Render, And Export Membership

Future compiler implementations should treat import and compile as a single
source-bundle validation boundary.

### Import

Import accepts:

- Mermaid source
- sidecar JSON metadata
- owner scope context when validating an activation candidate
- assistant surface context when validating an activation candidate
- compiler version

Import must preserve invalid user input so future admin UX can show precise
errors without destroying work in progress.

Phase 58 does not define zip, archive, or API packaging. It defines only source
bundle membership and file naming.

### Compile

Compile must validate Mermaid and sidecar JSON together before producing a
compiled workflow artifact.

Compile must:

- parse Mermaid as an allowed flowchart
- parse sidecar JSON
- validate sidecar JSON against the sidecar schema
- validate Mermaid node IDs and edge endpoints against sidecar metadata
- validate agent, operation, tool grant, policy, and predicate metadata
- reject metadata conflicts between Mermaid labels and sidecar execution fields
- reject unsupported graph features
- reject cycles without explicit caps
- reject unsafe audit projection
- return a validation report

Compile should produce compiled workflow JSON only when blocking errors are
absent. Runtime execution must never run from Mermaid or sidecar JSON directly.

### Render

Render means generating Mermaid from compiled workflow JSON plus safe sidecar
metadata.

Generated Mermaid must:

- preserve node IDs
- preserve edge IDs through sidecar or compiled metadata
- show safe execution summaries
- show agent names and types
- show schema refs, prompt refs, tool grants, operation types, loop caps, and
  terminal types when available
- omit prompt bodies and private runtime payloads

Generated Mermaid may choose a layout direction appropriate to the surface, but
layout-only differences must not change execution semantics.

### Export Membership

Until the admin builder phase defines packaging, an exportable planning bundle
contains:

- Mermaid source
- sidecar JSON
- compiled workflow JSON when available
- validation report when available

Exports must not include raw prompts, raw messages, provider payloads, raw tool
payloads, credentials, token digests, authorization headers, or hidden
reasoning.

## Round-Trip Rules

Round-trip behavior should keep source, compiled contract, and rendered graph
close enough that humans and agents can review changes safely.

Required preservation:

- workflow key
- node IDs
- edge IDs
- agent refs
- agent types
- schema refs
- prompt refs
- tool grant refs
- operation types
- policy refs
- edge conditions
- hard limits and loop caps
- terminal node types
- audit projection include/exclude lists

Allowed display-only changes:

- Mermaid whitespace
- safe line wrapping
- safe HTML line breaks
- layout direction when explicitly display-only
- style and class changes that do not imply execution behavior
- subgraph grouping when not promoted to execution metadata

Round-trip validation must fail if a regenerated or imported Mermaid graph
visually contradicts authoritative sidecar metadata.

## Diff Rules

Diffs should distinguish execution changes from display-only changes.

Execution diffs include:

- node added, removed, or changed
- edge added, removed, or changed
- condition changed
- schema ref changed
- prompt ref version or hash changed
- tool grant changed
- operation type changed
- policy changed
- loop cap changed
- retry, timeout, token, or cost budget changed
- audit projection changed
- owner scope or assistant surface support changed
- compiler version changed

Display-only diffs include:

- layout direction changes that do not alter execution
- whitespace changes
- safe label wrapping
- styling changes
- non-semantic grouping changes

Diff output must not reconstruct or expose:

- prompt bodies
- raw customer messages
- raw provider requests or responses
- raw tool arguments or results
- credentials
- token digests
- authorization headers
- hidden reasoning

Future activation gates should treat execution diffs as requiring validation,
eval comparison, and rollout review. Display-only diffs may still require
review, but they should not change runtime behavior.

## Ownership And Runtime Boundaries

Workflow source bundles may be owner-neutral as examples or templates, but
runtime execution cannot be owner-neutral.

Before future runtime execution, the platform must resolve:

- owner scope: tenant or organization
- assistant surface: storefront, organization catalog, admin, reporting, or
  another explicitly supported surface
- active assignment
- immutable workflow version
- tenant or organization authorization
- retrieval and AgentMemory knowledge scope
- tool grant authorization

Phase 58 only defines metadata shape for these concepts. It does not implement
assignment resolution or persistence.

## Sensitive Data Boundary

Source bundles, compiled examples, validation reports, audit projections, and
diff examples must not include:

- raw prompt bodies
- raw customer messages
- raw provider requests or responses
- raw tool arguments or results
- credentials
- token digests
- authorization headers
- hidden reasoning

Prompt refs, schema refs, tool grants, hashes, versions, owners, policy IDs,
node IDs, edge IDs, and safe status labels may appear when they are useful for
review, audit, or future admin UI.

## Contract Sections

This document owns the following Phase 58 details:

- Mermaid subset and visual consistency rules.
- Sidecar JSON Schema contract.
- Compiled workflow JSON Schema contract.
- Validation report schema and validation error taxonomy.
- Import, compile, render, round-trip, and diff behavior.
- Local validation expectations.
- Handoff requirements for Phases 59, 60, and 61.

## Deferred To Later Phases

- Phase 59: persistence, immutable workflow versions, assignments, and database
  constraints.
- Phase 60: custom JSON schema builder, schema routing, schema hashes, and
  structured output failure taxonomy.
- Phase 61: runtime compiler implementation and executable workflow engine.
- Phase 62: tool registry, grants, approvals, and side-effect classes.
- Phase 63: context, memory, and retrieval policy integration.
- Phase 64: admin builder UX, upload, preview, validation presentation, and
  diff UI.
- Phase 65: simulation, playground, trace replay, and audit overlays.
- Phase 66: eval gates, rollout discipline, rollback criteria, and kill
  switches.
- Phase 67: current runtime migration template and behavior parity rollout.
