# Workflow authority and lifecycle

## Current headless boundary

The old admin/widget HTTP surfaces are retired. New chat HTTP endpoints are not
exposed yet, and no legacy/fake inference replacement is routed. The original
workflow, Assistant, memory and LLM domains remain temporarily for retained
offline fixtures/evaluation until their coherent Sprint 4 retirement. Their
inference/memory queues are paused and the memory pruning cron is disconnected
from the owned QA target. New bootstrap performs no workflow/model seed.

The following sections document that retained legacy source contract, not a new
runtime adoption or the target engine. Protected schema/example/diagram bytes
remain compiler fixtures for now; they do not authorize execution in the new
assistant. Native same-conversation summary and durable chat acceptance will be
documented with their implemented engine/transport sprints.

## Retained legacy execution boundary

Live planned chat resolves through `LiveAssignmentResolver` and
`AssignmentBackedPlannedWorkflow`: execute a supported compiled assignment or
return bounded unavailable behavior. Missing/disabled/invalid/unselected
assignments cannot silently use the retired static engine. Template source
assets remain compiler inputs; their existence does not create runtime authority.

The resolver checks trusted owner/assistant/surface/environment/rollout scope,
valid immutable compilation, kill switch, required eval gate, matching live
adoption evidence and default-readiness seal. Some historical module comments
still describe an earlier unwired loader; current resolver/chat source and tests
control. Production/organization migration and arbitrary live graphs are deferred.

## Authoring and compiler

A source bundle combines Mermaid flowchart topology and sidecar JSON. Sidecar
metadata is authoritative for execution; Mermaid is reviewable topology, not
permissions. Recognizable contradictory labels/grants/predicates/operations fail
validation rather than silently choosing one interpretation.

Compile both sources together through the backend. Supported topology,
operations, prompt/schema/tool-grant references and server budgets are validated.
Cycles require explicit caps; unknown/unsupported or unbounded topology fails
closed. Preserve valid user input on validation failure and show safe diagnostics.
The browser editor, remote diagram links, comments/styles/layout, model output
and arbitrary JSON cannot authorize execution.

Compiled JSON is the executable artifact after trusted assignment resolution.
Stable node IDs and canonical source/graph/compiled/prompt/schema/grant/context
hashes support reproducible evidence. Display-only changes must not pretend to
change execution semantics; execution changes invalidate matching evidence.
Schema validation uses the implemented Draft 2020-12 subset in local
`SchemaValidator`, not a promise to execute every JSON Schema construct.
Typed predicates are validated. Errors expose safe code and JSON pointer, not
sensitive payload snippets. Ambiguous/unsafe evidence is rejected, not silently
redacted into a misleading artifact.

Protected inputs stay at these exact paths:

- [Mermaid](diagrams/agentic-workflow-builder/planned_tool_answer.mmd).
- [Sidecar](fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json).
- [Compiled example](fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json).
- [Validation example](fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json).
- [Schemas](schemas/agentic-workflow-builder/).

`Templates.PlannedToolAnswer` compiles the four source/example files. Docker and
native tests also load those paths; docs consolidation cannot move their bytes.

## Definitions, versions and assignments

Definitions group append-only immutable versions. Versions retain original
source, compiled output, validation report and canonical hashes. Invalid versions
may persist for correction/review but cannot activate. Never mutate an accepted
version in place or replace its historical evidence.

Assignments select a compatible immutable version for a trusted owner,
assistant, surface, environment and rollout scope. Tenant and organization owners
are mutually exclusive; trusted context queries verify membership/ownership.
Activation/replacement uses transactions and uniqueness/concurrency constraints;
competing writes cannot create multiple effective active assignments.

Agent nodes support the implemented text/JSON/tools modes; backend operations
retain their own authority and ceilings. A compiled reference does not bypass
provider/tool/runtime admission. Recovery reassigns a compatible known-good
version, disables/revokes adoption or uses controlled unavailable behavior.
It never restores an implicit static escape hatch or erases version history.

## Tools and approvals

Effective tools are registered tools ∩ granted tools ∩ validated schema ∩ trusted
runtime scope. The current `storefront_catalog_read_only` grant is bounded and
read-only. Registry entries specify trusted backend execution, not arbitrary code,
URLs, browser callbacks or model-provided credentials.

A workflow grant/model request is not approval. Side-effecting tools, commerce
writes and persisted approval-decision workflow are not implemented authority.
A future write design must include persisted scoped approval, expiry/revocation,
replay/idempotency protection and auditable operator UI before activation.

## Context, memory and retrieval

Context policies select only within server-owned ceilings and effective scope.
Artifacts cannot supply broader tenant allowlists or trusted memory provenance.
Prompt/schema/grant/context manifests and hashes bind evidence to actual inputs;
bounded counters report what was available, selected, omitted or unavailable.
`memory_write_executable` remains false for artifact-authored policy.

Accepted AgentMemory is durable, scoped PostgreSQL data derived from safe,
redacted accepted context: summaries, commitments, conclusions and negative
findings. ContextAssembler fits recent messages and accepted memory under the
attempt budget. Preserve safe-turn acceptance and provenance; neither simulation
nor arbitrary historical/model content becomes new accepted memory by itself.

Organization retrieval is limited to active knowledge-scope tenants and groups
live-fact enrichment by owning tenant/connection. Tool grants remain intersected
with trusted scope. Retrieval/citation/cache contracts are in the
[commerce contract](ecommerce-integration-contract.md); storefront search does
not invoke this live LLM orchestration.

## LLM attempts and admission

Unified attempts own bounded provider routing, schema/grounding validation,
retry/fallback reasons, usage/cost accounting and safe diagnostics. Distinguish
strict JSON/schema routes from native tool-capable routes; do not claim a model
capability from a generic provider label. Prompts use the established instruction
tiers; machine instructions are English and shopper-facing responses Spanish.

Model catalog admission is dynamic and exact-model/route/capability-specific.
Current configured budgets, profiles, provider pacing/privacy and schema support
control. Historical model names, prices and benchmarks are not frozen defaults.
Fake/deterministic evaluation is separate from explicitly authorized paid live
evaluation. Ambiguous provider timeout billing and async-memory accounting have
limits; report unknown cost/evidence honestly rather than manufacturing parity.

No raw prompts/transcripts/reasoning/provider/tool payloads or secrets enter
durable workflow traces or routine logs. Hash-only audit is the baseline;
bounded owner-audited prompt preview has the separate limits in the security
contract. Diagnostic summaries are not structural execution proof.

## Simulation and evidence

Simulation is ephemeral and bounded: deterministic scenarios, trace steps,
content-free action audit, hashes and safe counters. It must not call real
providers/tools/RAG, enqueue jobs, mutate commerce or write accepted memory.
Replay is a metadata overlay for comparison, not historical reexecution.
Hash mismatch means no parity claim; missing budget evidence remains unknown.

Source/compiled validation, deterministic simulation, shadow evaluation and live
adoption are distinct evidence classes. Do not count activation as adoption,
mocked provider success as paid live proof, or one surface/owner/environment as
another. Export limits/rejection rules are in the security contract.

## Evaluation, rollout and rollback

Required deterministic suites use `deterministic_shadow` and matching owner,
version, suite, runner, surface, environment, rollout and evidence hashes.
Every required case must pass; missing/stale/mismatched evidence blocks readiness.
A blocked activation/replacement leaves the previous assignment unchanged.

Live adoption requires trusted deterministic cohort selection, scope-bound live
evidence and explicit configured gates. Runtime selection and adoption are
separate. Thresholds are configuration, not historical universal constants.
Preserve content-free decisions/reasons, operator kill switch, revocation history
and compatible known-good immutable-version rollback.

Default readiness uses a separate seal, with matching pre/post smoke and verified
rollback evidence. Canary success alone does not satisfy default readiness.
Seal revocation is not implemented. Recovery uses supported assignment disable,
adoption revocation, kill switch or compatible-version reassignment, preserving
history; it does not replay customer turns or reactivate a retired engine.

Bootstrap is explicit and idempotent, creates a new version only when canonical
inputs change, and is not an application-startup side effect. Validate parity and
fail closed before provider work. Do not run mutating operator tasks merely to
inspect current state; see [operations](operations.md#retained-legacy-workflow-operations).

Phase 69's historical default flip/attempt/observation/rollback acceptance remained
unfinished. Phase 70 subsequently recorded assignment extraction/static retirement
and bounded staging observations/rollback. Preserve their dates/scopes as history,
not proof of current VPS, production or organization readiness. Production/
organization live migration remains deferred; local compatibility acceptance
makes no new runtime adoption or model-quality claim.
