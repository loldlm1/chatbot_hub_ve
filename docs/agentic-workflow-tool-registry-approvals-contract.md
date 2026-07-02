# Agentic Workflow Tool Registry And Approvals Contract

Generated: 2026-07-02

This document is the Phase 62 contract for Agentic Workflow Builder tool
registry entries, workflow tool grants, side-effect classes, approval policy,
and safe authorization metadata. It extends the Phase 57 architecture
contract, Phase 58 source-bundle and compiler contract, Phase 59 persistence
contract, Phase 60 schema-routing contract, and Phase 61 runtime engine.

Phase 62 is a backend and shadow-runtime hardening phase. It does not migrate
live chat execution to persisted workflow assignments, add approval UI, persist
operator approval decisions, add side-effecting tools, seed production
workflow versions, add eval gates, or add rollout behavior.

## Purpose

Tool execution must remain backend-owned and server-authorized.

A `tools` agent may return provider-native tool calls or tool-selection intent,
but model output is never execution authority. Before a tool can run, the
server must verify:

- the active immutable workflow version includes the referenced tool grant
- the tool grant resolves to app-managed registry definitions
- the requested tool is included in that grant
- the tool arguments satisfy the registry-owned JSON schema
- the trusted runtime scope can use that tool
- the side-effect class is executable in the current phase
- server-owned approval state exists when policy requires approval
- safe trace and audit projections exclude sensitive payloads

Prompt bodies, raw customer messages, raw provider payloads, raw tool
arguments, raw tool results, credentials, tokens, token digests, authorization
headers, and hidden reasoning must not be stored in registry metadata, grants,
validation reports, runtime traces, workflow-step metadata, logs, LiveView
assigns, browser payloads, or fixtures.

## Source Of Truth

The system tool registry is app-managed code. It is not workflow-authored.

Workflow versions may grant access to registry tools through source-bundle and
compiled workflow artifacts. Grants are safe metadata only; they do not execute
tools and they do not authorize by themselves.

Phase 62 uses artifact-first storage:

- registry definitions live in application modules
- grant definitions live in sidecar and compiled workflow JSON
- safe grant summaries may be stored in existing workflow-version JSONB fields
- no new database tables are required for the first implementation

## Registry Definition

A registry entry describes one backend-owned system tool. A safe registry
definition includes:

- tool name
- description from the provider-facing tool spec
- JSON parameter schema
- deterministic schema hash
- app-managed schema version
- source module or registry ref
- side-effect class
- approval requirement
- supported trusted scope kinds
- server handler ref
- argument validation policy
- result projection policy
- safe tags and flags

Current executable Phase 62 tools:

- `search_catalog`
- `search_products`
- `get_product_context`
- `get_live_facts`

The current registry wraps `AgenticAssistantPlatformVe.LLM.Tools` for
provider-facing names, descriptions, and parameter schemas. Workflow-specific
authorization metadata belongs to the `AgenticWorkflows` boundary.

`get_live_facts` remains `read_only` in Phase 62 because it reads
server-authorized volatile facts and does not mutate external commerce state.
Its registry metadata may record safe flags such as
`requires_server_credentials: true` and `external_dependency: true`, but it
must never expose credential values, token digests, connection setting IDs, or
authorization headers.

## Tool Grant Definition

A workflow tool grant is permission metadata for a workflow version.

A safe grant includes:

- grant ID
- side-effect class
- approval requirement
- tool refs
- tool schema versions and hashes
- argument validation policy
- result projection policy

The first executable grant is:

- `grant.storefront_catalog_read_only`

This grant may include only the current read-only storefront catalog tools:

- `search_catalog`
- `search_products`
- `get_product_context`
- `get_live_facts`

Mixed side-effect grants are not supported in Phase 62. A grant has one
side-effect class, and every tool in that grant must be compatible with it.

## Side-Effect Classes

Phase 62 preserves the existing source-bundle enum:

| Class | Meaning | Phase 62 executable? | Approval |
| --- | --- | --- | --- |
| `read_only` | Reads scoped platform or source data without mutation. | Yes | Optional, normally false |
| `write` | Mutates platform or source data. | No | Required |
| `external_side_effect` | Causes an externally visible side effect. | No | Required |
| `money` | Moves, captures, refunds, charges, discounts, or commits money. | No | Required |
| `admin` | Performs privileged admin or operator action. | No | Required |
| `destructive` | Deletes, disables, revokes, or irreversibly changes data. | No | Required |

Unknown side-effect classes fail closed.

## Approval Policy

Approval state is server-owned. Graph metadata, model output, tool arguments,
client params, or provider responses cannot satisfy approval requirements.

Phase 62 implements policy-only approval support:

- high-impact classes require approval
- approval-required tools are represented safely
- executable approval-required grants are blocked without server-owned
  approval state
- future admin/write examples remain non-executable
- approval request persistence and approval UI are deferred

Future approval work must define decision persistence, reviewer identity,
expiry, revocation, replay protection, audit events, and UI before any
side-effecting tool can execute.

Any Phase 62 future approval example is non-executable metadata. It must stay
outside the app-managed executable registry and outside active compiled
workflow contracts until a later phase defines the approval request data model,
reviewer authorization rules, idempotency contract, audit events, expiry,
revocation, replay protection, rollout gate, and operator UI.

## Runtime Authorization

Runtime authorization must fail closed before execution.

The authorizer must reject:

- malformed provider tool calls
- invalid JSON argument payloads
- unknown tools
- known but ungranted tools
- argument schemas that fail validation
- side-effect classes not executable in Phase 62
- approval-required tools without server-owned approval state
- attempts to satisfy approval through model output or tool arguments
- tenant or organization runtime scope mismatches
- unsafe metadata projections

Safe authorization metadata may include:

- tool grant ref
- tool name
- side-effect class
- approval required
- authorization status
- blocked reason code
- bounded tool name lists
- argument hash or argument field names

Safe authorization metadata must not include raw arguments or raw results.

## Validation Reports And Trace Metadata

Validation reports and runtime traces may include safe structural metadata only.
They must stay useful for debugging without becoming payload stores.

Allowed examples:

- `tool_grant_ref`
- `tool_name`
- `side_effect_class`
- `approval_required`
- `tool_authorization_status`
- `blocked_reason`

Forbidden examples:

- raw prompt bodies
- raw customer messages
- raw provider request or response bodies
- raw tool arguments
- raw tool results
- credentials
- tokens
- token digests
- authorization headers
- hidden reasoning

## Phase 62 Boundary

In scope:

- app-managed registry metadata
- current catalog grant validation
- side-effect and approval policy helpers
- safe validation report issue vocabulary
- source-bundle semantic grant validation
- compiled workflow grant validation
- shadow runtime tool authorization
- blocked approval-gated future example
- focused tests and roadmap documentation

Out of scope:

- live chat migration to persisted assignments
- feature-flagged live enforcement
- approval UI
- approval decision persistence
- side-effecting admin/write/money/destructive tools
- production seed activation
- eval and rollout gates
- browser-visible workflow APIs

## Future Handoff

Later phases should build on this contract:

- Phase 63 can attach graph-visible context, memory, and retrieval policy to
  tool authorization decisions.
- Phase 64 can display grant metadata, validation errors, and approval
  requirements in the admin builder UX without exposing payloads. It should
  not add approval decisions unless a dedicated approval persistence contract
  exists.
- Phase 65 can replay safe tool authorization traces.
- Phase 66 can require eval and rollout gates before activation, including
  blocked approval-required examples.
- Phase 67 can migrate the current live runtime to persisted assignments after
  parity and rollout criteria are proven.
