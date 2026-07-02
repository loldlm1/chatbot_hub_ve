# Agentic Workflow Context, Memory, And Retrieval Policy Contract

Generated: 2026-07-02

This document is the Phase 63 contract for graph-visible context assembly,
AgentMemory, recent-message, compaction, retrieval, organization knowledge
scope, prompt manifest, and workflow-state policy in the Agentic Workflow
Builder. It extends the Phase 57 architecture contract, Phase 58 source-bundle
and compiler contract, Phase 59 persistence contract, Phase 60 schema-routing
contract, Phase 61 runtime engine, and Phase 62 tool registry and approval
contract.

Phase 63 is a backend contract, validation, and shadow-runtime hardening phase.
It does not migrate live chat execution to persisted workflow assignments, add
admin builder UI, add simulation UI, add eval gates, add rollout gates, seed
production workflow versions, or activate a workflow version.

## Purpose

Context selection is execution behavior. It decides which bounded redacted
messages, derived memories, summaries, retrieval facts, live facts, and
server-owned workflow state can become model input.

Workflow source bundles must therefore describe context behavior through
validated policy metadata, not prompt prose. The policy should make the current
storefront workflow reviewable while preserving the existing runtime boundary:

- AgentMemory remains the app-owned memory context.
- RAG remains the app-owned retrieval context.
- `Assistants.RuntimeScope` remains the trusted runtime owner and knowledge
  scope input.
- The workflow engine remains a graph walker with injected node handlers.
- Model output never authorizes retrieval scope, tenant scope, organization
  scope, memory writes, tool access, approvals, or side effects.

## Source Of Truth

The source bundle owns policy metadata through `policies.context`. The compiled
workflow owns the normalized runtime-readable context policy. Runtime code must
execute from compiled workflow JSON only after tenant or organization runtime
scope and assistant surface assignment have been resolved.

Mermaid labels may show safe policy refs and major limits for review, but they
do not authorize context selection or retrieval. Sidecar metadata remains
authoritative.

## Sensitive Data Boundary

Context, memory, retrieval, prompt manifest, workflow-state, validation-report,
runtime-trace, fixture, log, LiveView assign, and browser payload metadata must
not include:

- raw prompt bodies
- raw customer messages
- raw transcripts
- raw provider requests or responses
- raw tool arguments or results
- credentials
- tokens
- token digests
- authorization headers
- hidden reasoning
- e-commerce connection secrets
- unrestricted tenant or organization identifiers that expand retrieval scope

Allowed metadata includes:

- policy refs
- schema refs and hashes
- prompt refs and hashes
- safe layer names
- phase names
- source ranges
- bounded counts
- token estimates
- omission reasons
- query hashes
- retrieval mode
- top-k
- result counts
- live-facts status
- retrieval trace public IDs
- owner scope mode names
- safe status labels
- deterministic blocked-reason codes

## Workflow-Level Context Policy

The workflow-level context policy is the hard ceiling for context behavior.
Future agent-level or node-level overrides may narrow behavior inside this
ceiling, but they must not expand retrieval, memory visibility, prompt content
visibility, recent-message windows, live facts, tool grants, or workflow-state
projection.

The canonical policy ref format is:

```text
policy.context.<name>
```

The first storefront policy is:

```text
policy.context.storefront_context_v1
```

## AgentMemory Policy

AgentMemory policy controls memory visibility. It does not execute memory
writes by itself.

Safe fields:

- `mode`: `none`, `read_only`, or `read_write`
- `read_layers`: bounded layer declarations
- `write_mode`: `none`, `completed_safe_turn_only`, or `metadata_only`
- `write_executable`: boolean, required to be `false` in Phase 63
- `context_assembler_ref`: safe module or policy ref
- `query_plan_ref`: safe module or policy ref

Allowed read layer names are the current app-owned AgentMemory concepts:

- `summary`
- `current_state`
- `peer_card`
- `commitments`
- `relevant_conclusions`
- `contradictions`
- `negative_findings`
- `stale_markers`
- `recent_transcript`
- `workflow_state`

Planner-authored durable memory writes are forbidden. Planner output may carry
non-persistent annotations such as intent, follow-up references, and evidence
gaps, but durable memory changes must continue through completed-safe-turn
AgentMemory event ingestion, reasoning attempts, validation, acceptance, and
app-owned persistence.

## Recent Messages And Compaction Policy

Recent-message policy defines safe bounded transcript participation:

- source must be redacted recent messages
- windows must be bounded by count or existing app policy refs
- source ranges may be stored
- raw transcript text must not be stored in workflow artifacts or traces

Compaction policy defines how long-session summaries participate in context:

- summaries are app-owned AgentMemory products
- session summary and current-state summaries may be selected by policy
- compaction policy may declare threshold names or safe refs
- policy metadata must not store summary content

## Retrieval Policy

Retrieval policy controls what the workflow may ask the app-owned RAG boundary
to do. It does not authorize by itself.

Safe fields:

- `scope`: `owner_derived` or `explicit_knowledge_scope_only`
- `scope_source`: `trusted_runtime_scope`
- `mode`: `none`, `lexical`, `vector`, or `hybrid`
- `top_k`: bounded integer, not above the app RAG cap
- `live_facts`: `disabled`, `server_authorized_optional`, or
  `server_authorized_required`
- `trace_projection`: safe projection ref
- `tool_scope_intersection`: true

Source bundles and compiled artifacts must not contain:

- tenant database IDs to search
- tenant public IDs to search
- organization tenant allowlists
- client-provided retrieval scopes
- model-provided retrieval scopes
- browser-provided scope expansion

Runtime retrieval scope must be derived from trusted server state:

- tenant assistants derive a tenant runtime scope for their own tenant
- organization assistants derive allowed tenant IDs from active knowledge
  scope memberships through `Assistants.RuntimeScope`

## Organization Knowledge Scope Policy

Organization knowledge scope is a security boundary. It is not an advisory
retrieval option.

Safe organization policy fields:

- `mode`: `explicit_knowledge_scope_only`
- `scope_source`: `trusted_runtime_scope`
- `allow_artifact_tenant_ids`: false
- `allow_global_tenant_search`: false

Disabled organizations, assistants, knowledge scopes, or memberships cannot
authorize retrieval. Source-bundle metadata cannot override this.

## Manifest Projection Policy

Prompt and context manifests are audit evidence. They must remain hash-based
and metadata-only.

Allowed projection categories:

- layer names
- prompt layer IDs
- owner, phase, tier, and format labels
- content hashes
- token estimates
- source ranges
- selected or omitted layer names
- omission reasons
- query hashes
- retrieval trace public IDs
- retrieval mode
- top-k
- result count
- live-facts status
- policy refs and versions

Forbidden projection categories:

- prompt bodies
- message content
- transcript content
- provider request or response bodies
- tool arguments or results
- credentials
- tokens
- token digests
- authorization headers
- hidden reasoning

## Workflow-State Projection Policy

Workflow-state projection may expose only server-owned state needed to route,
debug, or simulate the graph safely.

Allowed examples:

- planner stage
- allowed next action labels
- LLM attempt counts
- planner attempt counts
- tool round counts
- loop limits
- terminal status
- selected edge IDs
- selected node IDs
- safe blocked-reason codes

Model output may contribute validated node outputs, but server-owned counters,
routing state, validation status, and terminal state remain authoritative.

## Runtime And Trace Policy

Phase 63 runtime integration is shadow-only. It should compile normalized
context policy into `AgenticWorkflows.Runtime.CompiledWorkflow` and expose safe
policy decisions through `AgenticWorkflows.Runtime.Trace`.

Trace metadata may include:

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

Trace metadata must remain bounded and must pass artifact-safety checks.

## Tool Grant Intersection

Tool grants do not bypass retrieval policy. A read-only catalog tool grant is
usable only inside the trusted tenant or organization runtime scope and active
knowledge-scope rules. Model tool calls and tool arguments must not expand
retrieval scope.

Phase 63 may attach context and retrieval policy refs to tool authorization
metadata. It must not add new side-effecting tools or approval decisions.

## Phase 63 Boundary

In scope:

- context/memory/retrieval policy contract
- sidecar and compiled-workflow schema updates
- validation report issue vocabulary
- canonical fixture updates
- policy normalization modules
- source-bundle validation
- safe workflow-version policy summaries
- compiled runtime policy metadata
- shadow adapter policy metadata flow
- safe trace projection
- tenant and organization scope regression tests

Out of scope:

- live chat migration to persisted workflow assignments
- admin builder UI
- browser-visible workflow APIs
- simulation/playground UI
- trace replay UI
- eval gates
- rollout gates
- production bootstrap seed
- approval request persistence
- side-effecting tools
- cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, or money movement

## Future Handoff

- Phase 64 can display normalized policy metadata in upload, preview,
  validation, and diff surfaces without exposing raw payloads.
- Phase 65 can simulate selected context layers, retrieval policy decisions,
  and safe trace overlays.
- Phase 66 can include context, memory, retrieval, prompt-manifest, and
  knowledge-scope changes in eval and rollout gates.
- Phase 67 can use the compiled policy contract when migrating the current
  storefront workflow template to persisted assignments.
