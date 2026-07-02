# Agentic Workflow Simulation, Trace Replay, And Audit Contract

Phase 65 adds an operator-facing simulation and trace-inspection boundary for
immutable agentic workflow versions. This contract is the source of truth for
what Phase 65 may execute, project, audit, and hand to the existing admin
workflow-builder pages.

Status: implemented on 2026-07-02 for existing tenant and organization builder
pages. Phase 66 owns eval gates, rollout gates, canary controls, kill switches,
and activation blocking based on simulation evidence.

## Scope

Simulation is a deterministic shadow-runtime exercise of a selected workflow
version. It exists to help an operator inspect routing, policy metadata, tool
authorization outcomes, loop counters, terminal status, and approximate budget
shape before later eval and rollout work.

Phase 65 starts with the storefront `planned_tool_answer` workflow and curated
app-managed scenarios. Tenant and organization builder surfaces may both call
the simulation API, but unsupported workflow shapes must fail closed with a
safe unsupported-state projection.

## Persistence And Audit

Detailed simulation traces are ephemeral in Phase 65. They may live in process
memory or LiveView assigns for the current operator interaction, but they must
not be written to a new simulation table or durable transcript store.

Only safe bounded `Audit.Event` metadata may be persisted for operator actions.
Allowed audit metadata includes owner scope kind, workflow public ID, workflow
version public ID, scenario ID, result status, terminal status, selected node
and edge counts, trace event count, safe reason codes, and approximate budget
labels.

Audit metadata must not include Mermaid source, source bundle JSON, compiled
workflow JSON, raw prompts, raw customer messages, provider payloads, tool
arguments, tool results, credentials, tokens, token digests, authorization
headers, hidden reasoning, unrestricted transcript content, or raw trace event
payloads.

## Simulation Inputs

Scenario input is app-managed and allowlisted. The initial scenario catalog for
`planned_tool_answer` is:

- `fast_answer`
- `needs_clarification`
- `tool_assessment_success`
- `unauthorized_tool_call`
- `capability_gap`
- `schema_failure`

Scenario labels, descriptions, and runtime inputs must be bounded and safe by
construction. Scenario runtime inputs may only map to the deterministic shadow
adapter context, such as planner decisions, simulated tool-call metadata,
workflow state after tool assessment, final-answer validation status, scope
kind, and bounded organization tenant counts.

Operator-provided overrides, when supported, must be structured, allowlisted,
bounded, and normalized before use. Phase 65 must not accept arbitrary customer
message text or prompt-body input as simulation data.

Unknown scenario IDs must fail closed.

## Execution Boundary

Simulation may compile a valid persisted workflow version and run a deterministic
shadow adapter. It must not call live chat runtime entrypoints, live LLM
providers, external HTTP APIs, RAG queries, live facts reads, memory writes,
Oban jobs, catalog syncs, real tool handlers, e-commerce mutations, approvals,
activation, rollout, cart, checkout, order mutation, product mutation, support
handoff, email, or money movement.

Valid simulation requires:

- a workflow owned by the supplied tenant or organization scope
- an active workflow
- a workflow version belonging to that workflow
- a `valid` workflow version status
- an executable compiled workflow artifact
- a supported deterministic simulation handler
- a known scenario ID for that handler

Invalid, missing, inactive, cross-owner, unsupported, or unsafe inputs must
return safe reason codes and never leak raw artifact or runtime payloads.

## Safe Projection

Simulation result projections are the only data shape that browser-facing admin
surfaces may assign or render. Raw runtime structs, raw scenario context, raw
trace structs, and raw compile errors must not be assigned to LiveViews.

The projection may include:

- workflow key, workflow public ID, version public ID, graph hash, and compiled
  hash
- result status and safe reason code
- selected node IDs and selected edge IDs
- evaluated condition results
- terminal node ID and terminal status
- loop counters and compact loop usage
- bounded expanded step rows
- context, retrieval, memory, manifest projection, and organization-scope
  policy metadata
- tool authorization status, grant refs, side-effect class, blocked reason,
  argument field names, and argument hashes
- safe graph overlay metadata
- approximate budget labels and selected-path counters

The projection must not include raw prompts, raw messages, provider request or
response bodies, tool arguments, tool results, credentials, tokens, token
digests, authorization headers, hidden reasoning, unrestricted transcript
content, or raw operator-entered text.

Every projection returned by the context API must pass artifact safety checks.

## Trace Replay

Trace replay in Phase 65 means overlaying safe trace metadata against a selected
immutable workflow version. Replay must not reconstruct historical prompts,
messages, provider payloads, tool payloads, tool results, hidden reasoning, or
raw transcripts.

Replay input may only contain bounded metadata shaped like the safe runtime
trace metadata: selected node IDs, selected edge IDs, condition results, loop
counts, terminal status, terminal node ID, event count, graph hash, compiled
hash, workflow key, and workflow version public ID.

Replay must reject unsafe keys, unsafe values, oversized lists, oversized maps,
and workflow-version mismatches with safe reason codes. Graph hash and compiled
hash mismatches must be shown as safe warnings against the selected immutable
version and must never silently claim parity.

Replay projections may include bounded step-audit rows derived from safe trace
metadata: node ID, node kind, edge ID, condition result, terminal status,
loop-count metadata, policy refs, tool grant refs, tool authorization status,
blocked reason, error code, and safe status. Step-audit rows must not include
raw prompts, messages, provider payloads, tool arguments, tool results, hidden
reasoning, credentials, tokens, token digests, or authorization headers.

## Budget Estimates

Budget estimates are approximate diagnostic projections. They may use compiled
workflow hard limits, max LLM attempts, max planner attempts, max tool rounds,
deadline metadata, route refs, selected-path counters, token-budget metadata,
and cost-budget metadata when such metadata is already present in the safe
compiled artifact.

Budget estimates must not query provider pricing, call providers, execute live
tools, make activation decisions, block rollout, or claim eval success. Missing
token or cost metadata must be represented as `unknown`.

## Tenant And Organization Scope

Tenant workflow simulation must be scoped through the tenant owner scope.
Organization workflow simulation must be scoped through the organization owner
scope. A tenant workflow version must never be simulated from an organization
builder scope, and an organization workflow version must never be simulated from
a tenant builder scope.

Organization simulation metadata may expose only safe organization identifiers
and bounded allowed-tenant counts derived from trusted runtime scope or
server-owned context. Artifact-provided tenant IDs must not expand retrieval
scope.

## Phase 66 Handoff

Phase 65 does not add eval gates, rollout gates, canary controls, kill
switches, activation blocking, prompt editing, approval-decision persistence, or
live chat migration. Phase 66 owns the policy that relates simulation evidence
to golden eval tasks, rollout gates, activation criteria, canary controls, kill
switches, and rollback decisions.
