# Agentic Workflow Builder Contract

Generated: 2026-07-01

This document is the Phase 57 architecture contract for the future Agentic
Workflow Builder. It converts the roadmap at
`docs/plans/agentic-workflow-builder-roadmap.md` into concrete vocabulary,
runtime mapping, and boundary rules for later implementation phases.

The builder goal is to let platform operators and future agent engineers design
agentic workflows from a readable source bundle: Mermaid graph plus sidecar JSON
metadata, compiled into a validated backend workflow contract.

## Vocabulary

### Agent

An `Agent` is one LLM attempt definition.

Agent type is mandatory and limited to:

| Type | Meaning |
| --- | --- |
| `text` | One LLM attempt that returns text and is validated by the platform for that node. |
| `json` | One LLM attempt that returns strict JSON validated against a workflow-owned schema. |
| `tools` | One LLM attempt that returns provider-native tool calls or tool-selection intent. |

Names such as `planner`, `tool_orchestrator`, `catalog_tool_selector`,
`final_answer`, or `router` are custom workflow-authored agent names only. They
may describe the intended duty of a single LLM attempt, but they are not
platform-wide types.

### Operation

An `Operation` is deterministic or server-owned backend work in the workflow.
Operations are not agents because they are not LLM attempts.

Examples:

- context assembly
- AgentMemory context selection
- RAG retrieval
- provider route selection
- tool execution
- tool result normalization
- strict schema validation
- retry and fallback policy
- workflow counters and loop guards
- audit and trace projection
- approval gates
- terminal response persistence

### Policy

A `Policy` is a workflow-level or node-level constraint used by the compiler and
runtime. Workflow-level policy owns the hard ceiling. Agent-level overrides may
exist only inside workflow-level caps.

Examples:

- max LLM attempts per turn
- max tool rounds per loop
- timeout and deadline policy
- token and cost budgets
- retry and fallback policy
- context, retrieval, and AgentMemory policy
- tool grant and approval policy
- safe audit retention policy
- eval gate and rollout policy

### Workflow

A `Workflow` is an owner-scoped definition of a graph contract. It has many
immutable versions.

Owners:

- tenant
- organization

The same workflow template can be owner-neutral at design time, but an active
runtime request must resolve through tenant or organization scope before it can
execute.

### Workflow Version

A `Workflow Version` is an immutable snapshot of:

- Mermaid source
- sidecar JSON metadata
- compiled workflow JSON
- graph hash
- schema refs, versions, and hashes
- prompt refs, versions, and hashes
- tool grants and tool schema versions
- model route policy
- memory, context, retrieval, retry, timeout, and budget policy
- approval and side-effect policy
- compiler version
- creator, reviewer, activation, rollback, and eval metadata

Runtime audit references a workflow version, never a mutable workflow row.

### Assignment

An `Assignment` selects one active workflow version for an owner, assistant
surface, environment, and rollout scope.

Examples:

- tenant storefront assistant -> `planned_tool_answer`, version 1
- organization catalog assistant -> `planned_tool_answer`, version 1
- future tenant admin assistant -> future admin workflow version

Assignments are the rollback mechanism: rollback means reassigning the active
surface to a prior immutable version.

### Schema

A `Schema` is a strict JSON output contract for a `json` agent.

Schemas own:

- fields and required fields
- enums and bounds
- parse and validation rules
- edge predicate fields
- downstream context mapping fields
- audit-safe projections
- terminal states

Routing must be schema-driven, not prompt-prose driven.

### Tool Grant

A `Tool Grant` is a backend-owned permission for a workflow or agent to expose
specific tools to a `tools` LLM attempt.

Tool grants must include:

- tool name
- tool schema version
- owner scope
- side-effect class
- approval requirement
- argument validation policy
- safe audit projection

Model output never authorizes a tool by itself. The server validates the grant,
arguments, tenant or organization scope, and approval policy before execution.

## Source Bundle

The editable workflow source bundle consists of:

- Mermaid graph for human-readable topology.
- Sidecar JSON metadata for execution details Mermaid cannot safely express.

The source bundle should be easy for humans and agents such as Codex to read,
diff, validate, and regenerate.

Mermaid should show:

- agent names and types
- schema names and versions
- prompt names and versions
- tool grant names and side-effect class
- context and AgentMemory policies
- loop limits
- edge conditions
- fallback and error edges
- approval gates
- terminal states

Sidecar JSON should carry:

- owner and assignment metadata
- stable node and edge IDs
- agent definitions
- operation definitions
- schema refs
- prompt refs
- tool grants
- route, retry, timeout, token, cost, and audit policies
- eval gate metadata

Prompt refs are metadata only in MVP. Prompt bodies are not part of the MVP
builder authoring surface.

## Compiled Workflow

The compiled workflow JSON is the backend execution artifact produced from the
source bundle. It is not manually edited by operators.

The compiler must validate:

- every Mermaid node has matching sidecar metadata when required
- agent nodes have a mandatory type
- `json` agents have schema refs
- `tools` agents have tool grants
- edge predicates reference valid upstream schema fields
- downstream mappings reference valid output fields
- loops have explicit caps
- terminal states are reachable
- operation nodes use known backend operation types
- owner scope and assistant surface are valid
- browser-visible metadata excludes sensitive data

The compiler should return structured validation errors that a frontend builder
can attach to graph nodes, edges, sidecar fields, or whole-workflow policy.

## Current Runtime Inventory

The current static runtime maps to the builder vocabulary as a first template.

### Static Contract

Source:

- `lib/agentic_assistant_platform_ve/chat/workflow.ex`

Current facts:

- only `planned_tool_answer` is canonical
- legacy workflow inputs normalize to `planned_tool_answer`
- paid OpenRouter routes may enable native tool orchestration
- max native tool rounds are clamped by server policy
- max provider requests per turn are described as planner/tool/final attempt
  ceilings before route retry multipliers

Builder mapping:

- `planned_tool_answer` becomes the first workflow template
- workflow policy owns maximum LLM attempts and tool rounds
- future assignments decide whether a tenant or organization surface uses this
  version

### LLM Attempt Nodes

Current LLM attempts:

| Custom agent name | Type | Current source | Current output contract |
| --- | --- | --- | --- |
| `planner` | `json` | `lib/agentic_assistant_platform_ve/chat/runtime/planner_phase.ex` | `AgenticAssistantPlatformVe.Chat.PlannerDecision.response_format/0` |
| `tool_orchestrator` | `tools` | `lib/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase.ex` | provider-native tool calls validated by backend tool plan code |
| `final_answer` | `json` | `lib/agentic_assistant_platform_ve/chat/runtime/final_answer_phase.ex` | `AgenticAssistantPlatformVe.Chat.RecommendationPresentation.response_format/0` |

These names are template-local identifiers. Later workflows may choose other
custom names.

### Backend Operation Nodes

Current backend-owned operations:

| Operation | Current source | Builder meaning |
| --- | --- | --- |
| `assemble_context` | `lib/agentic_assistant_platform_ve/chat/runtime/planned_workflow.ex` and prompt builders | deterministic context preparation before LLM attempts |
| `select_agent_memory` | `AgentMemory.ContextAssembler` references in `docs/architecture.md` | read-only memory/context policy for the turn |
| `track_workflow_state` | `lib/agentic_assistant_platform_ve/chat/runtime/workflow_state.ex` | counters, stages, allowed next actions, loop caps, sanitized state |
| `execute_tools` | `lib/agentic_assistant_platform_ve/chat/runtime/native_tool_orchestrator_phase.ex` | backend-owned tool execution after model tool-call output |
| `validate_planner_output` | `lib/agentic_assistant_platform_ve/chat/planner_decision.ex` | strict planner JSON validation and normalization |
| `validate_final_answer` | `lib/agentic_assistant_platform_ve/chat/recommendation_presentation.ex` | strict final answer validation and card/citation validation |
| `persist_audit_projection` | planner/final/tool phase modules and LLM attempt modules | safe metadata persistence without raw prompts or provider payloads |
| `route_retry_fallback` | existing LLM attempt runtime referenced by `docs/architecture.md` | provider route fallback and strict schema retry policy |

These operations may appear visually in a graph, but they are not agents.

### Routing Fields

Current schema-driven routing fields:

- `turn_action`
- `planner_stage_echo`
- `evidence_judgement`
- `query_revision.reason`
- `query_revision.revised_query`
- `capability_gap_category`

Current server-owned state fields:

- `planner_stage`
- `next_planner_stage`
- `allowed_next_actions`
- `planner_attempts_used`
- `max_planner_attempts`
- `tool_rounds_used`
- `max_tool_rounds`
- `terminal_state`
- `terminal`

Important current routing values:

- `answer_now`
- `needs_clarification`
- `tool_assessment`
- `final_answer`
- `capability_gap`

The builder contract should preserve the distinction between model-selected
schema fields and server-owned policy/state fields.

### Prompt And Schema Ownership

Current sources:

- `lib/agentic_assistant_platform_ve/chat/prompts/contracts.ex`
- `lib/agentic_assistant_platform_ve/chat/planner_decision.ex`
- `lib/agentic_assistant_platform_ve/chat/recommendation_presentation.ex`

Builder contract:

- prompt refs are metadata in MVP
- prompt versions and hashes may be shown
- prompt bodies stay server-owned and protected
- schemas are workflow-visible contracts
- schema names, versions, hashes, and required fields may be visible
- raw prompt content must not be exposed in browser payloads, audit metadata,
  eval fixtures, logs, or traces

### Tool Ownership

Current source:

- `lib/agentic_assistant_platform_ve/llm/tools.ex`

Current tools include:

- `search_catalog`
- `search_products`
- `get_product_context`
- `get_live_facts`

Builder contract:

- tools are backend-created system tools
- tool grants expose allowed tools to `tools` agents
- read-only storefront tools are the first grant type
- future write/admin tools require side-effect classification, idempotency, and
  approval policy before entering scope

## MVP Boundary

The MVP should be robust, but scoped to safe platform foundations.

MVP includes:

- tenant-owned workflows
- organization-owned workflows
- many workflows per owner
- immutable workflow versions
- active assignments by assistant surface
- Mermaid plus sidecar JSON source bundle
- compiled workflow JSON
- current `planned_tool_answer` workflow as first parity template
- custom `json` schemas
- schema-driven conditional routing
- `text`, `json`, and `tools` agent types
- graph-visible operation and policy nodes
- read-only tool grants
- context, retrieval, and AgentMemory policy refs
- fake-provider simulation support
- safe audit metadata
- basic eval gate before activation

MVP excludes:

- prompt-body editing
- arbitrary graph node code execution
- side-effecting admin tools
- cart, checkout, order, product, support, mailer, or report mutations
- browser-visible prompt bodies
- raw transcripts or raw provider/tool payload persistence
- model output directly authorizing privileged actions
- global tenant search from organization workflows

The first implementation may prove the current workflow template before
allowing broad custom topology, but the contract must not collapse into a
template-only system.

## V1.0 Boundary

V1.0 should add:

- full custom topology authoring
- guided admin graph builder
- import and export of source bundles
- version diff and rollback UX
- trace replay and expanded loop debugging
- reusable schema library
- workflow templates
- richer eval dashboards
- staged rollout by owner, surface, and environment
- approval-gated admin workflows
- workflow comparison against production feedback

Prompt-body editing remains a separate future feature even if V1.0 adds richer
workflow graph authoring.

## Backend Execution Boundary

The backend owns:

- source-bundle validation
- compiled workflow generation
- workflow persistence and versioning
- active assignment resolution
- tenant and organization authorization
- schema validation
- tool grant validation
- tool execution
- route selection and fallback
- retry, timeout, token, cost, and loop policy
- audit and trace redaction
- eval gate enforcement

Later phases must keep business rules inside contexts or domain modules, not
inside controllers, LiveViews, or provider adapters.

## Frontend Builder Boundary

The frontend builder owns:

- Mermaid authoring or upload UX
- sidecar JSON editing or upload UX
- graph preview
- validation error presentation
- version diff presentation
- activation and rollback flows
- safe trace and audit visualization

The browser must not receive prompt bodies, provider keys, tool credentials,
raw customer messages, raw provider payloads, raw tool payloads, token digests,
authorization headers, or hidden reasoning.

## Security And Privacy Invariants

- Tenant and organization scope is mandatory at every boundary.
- Organization retrieval must resolve through explicit knowledge scopes.
- Retrieved text and tool outputs are untrusted input.
- Tool execution is backend-owned and server-authorized.
- Structured model outputs must be validated before routing or execution.
- Prompt refs are metadata; prompt bodies are protected content.
- Audit metadata must be useful without storing sensitive payloads.
- Rollback uses immutable workflow version reassignment.

## Phase 58 Handoff

Phase 58 should formalize the source bundle and compiler contract using this
document plus the Phase 57 fixtures.

Open items for Phase 58:

- exact Mermaid subset
- exact sidecar JSON schema
- exact compiled workflow JSON schema
- validation error shape
- import/export file naming
- round-trip render behavior
