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
