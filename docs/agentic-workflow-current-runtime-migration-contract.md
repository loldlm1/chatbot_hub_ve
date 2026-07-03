# Agentic Workflow Current Runtime Migration Contract

Generated: 2026-07-03

This document is the Phase 67 contract for migrating the current storefront
`planned_tool_answer` workflow from a hidden static live runtime assumption to a
persisted, eval-gated, assignment-backed workflow template.

Phase 67 does not make persisted workflow assignments the global live chat
default. It creates a controlled adoption path for one tenant storefront
staging scope, proves parity with the current static runtime, and keeps default
or unmigrated traffic on `AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow`.

## Implementation Status

Status on July 3, 2026: Phase 67 is implemented for the scoped staging slice.

Completed outputs:

- app-managed `planned_tool_answer` template loader
- idempotent Phase 67 bootstrap seed function and Mix task
- pure runtime adoption policy with static default behavior
- live assignment resolver with eval-gate and kill-switch checks
- strict supported-shape validator for the current template
- assignment-backed adapter that delegates provider/tool/persistence behavior
  to the existing planned workflow runtime
- chat facade branch that selects assignment-backed execution only through
  trusted server-side policy and config
- safe runtime adoption metadata in provider requests, attempts, workflow
  steps, and audit events
- focused integration coverage for selected assignment-backed widget traffic
  and missing-assignment fail-closed message traffic
- staging rollout and rollback runbook

No rendered admin UI status was added in Phase 67 because existing builder
gate, activation, rollback, simulation, and audit surfaces were sufficient for
the scoped rollout. Browser QA is therefore not applicable for Phase 67 unless
a later change adds rendered UI.

Still deferred:

- production default assignment-backed execution
- live-provider evals as required gates
- percentage or cohort canaries
- observation windows and automated rollback triggers
- organization catalog live runtime migration
- prompt-body editing
- approval-decision persistence
- side-effecting tools

## Scope

Phase 67 adds:

- an app-managed `planned_tool_answer` workflow template source
- idempotent operator-controlled bootstrap for tenant storefront staging
- required eval gate verification before assignment-backed live execution
- server-side runtime adoption eligibility checks
- supported-template shape validation for live execution
- safe runtime adoption metadata
- assignment-backed `planned_tool_answer` live adapter for the current template
- chat facade integration that preserves static default behavior
- staging rollout and rollback documentation

Phase 67 does not add:

- production default assignment-backed execution
- organization catalog live migration
- arbitrary live graph topology execution
- prompt-body editing
- browser-visible prompt bodies
- approval decision persistence
- side-effecting tools
- cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, or money movement
- live-provider evals as required gates
- percentage canaries, cohort routing, observation windows, or production
  feedback comparison automation
- automatic application-startup data seeding

## Runtime Sources

Phase 67 recognizes two runtime sources for `planned_tool_answer`.

### Static Runtime

The static runtime is the current default:

```text
AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow
```

Default, production, unsupported, and unmigrated traffic must continue through
the static runtime unless a trusted server-side adoption policy selects the
assignment-backed path.

Static runtime fallback is allowed only for traffic that was not explicitly
selected for assignment-backed rollout.

### Assignment-Backed Runtime

The assignment-backed runtime is selected only for explicitly eligible tenant
storefront staging traffic. It resolves the active immutable workflow version
through:

```text
AgenticAssistantPlatformVe.AgenticWorkflows.Runtime.Loader
```

After loading, the live adapter must validate that the compiled workflow is the
supported Phase 67 `planned_tool_answer` template before any provider call or
tool authorization step.

Assignment-backed traffic must fail closed if assignment loading, compilation,
eligibility, gate verification, kill-switch checks, or shape validation fail.
It must not silently fall back to the static runtime after the rollout policy
has selected the assignment-backed path.

## First Rollout Target

The first Phase 67 rollout target is:

- owner scope: tenant
- assistant surface: `storefront`
- environment: `staging`
- rollout scope: explicit non-default scope such as `assignment_live`
- workflow contract: `planned_tool_answer`

Organization catalog assignments remain shadow/admin-visible only. They may be
used by loader, builder, simulation, and eval tests, but live organization
catalog runtime migration is out of scope for Phase 67.

## Bootstrap Contract

Bootstrap must be explicit and operator-controlled. Phase 67 should provide an
idempotent Mix task or seed function that can:

- identify a tenant by trusted server-side input
- create or verify the tenant-owned `planned_tool_answer` workflow row
- create a new immutable valid workflow version only when canonical artifact
  hashes changed
- use the canonical Mermaid, sidecar JSON, compiled workflow JSON, and
  validation report fixture as the app-managed template source
- run or verify deterministic required eval evidence
- evaluate the activation gate for the same owner, surface, environment, and
  rollout scope
- optionally activate the tenant storefront staging assignment
- print only a compact safe summary

Bootstrap must not:

- run automatically during application startup
- create organization live runtime assignments
- print widget tokens, integration tokens, credentials, raw prompts, raw
  messages, provider payloads, tool payloads, authorization headers, token
  digests, or hidden reasoning
- trust browser params or model output for owner, surface, or workflow
  selection

Safe bootstrap summary fields include:

- workflow public ID
- workflow key
- workflow version public ID
- assignment public ID
- eval run public ID
- gate decision public ID
- graph hash
- sidecar hash
- compiled hash
- environment
- rollout scope
- activation status
- blocked reason code

## Runtime Adoption Eligibility

Before live chat may execute an assignment-backed workflow, all checks below
must pass.

Required checks:

- workflow contract is `planned_tool_answer`
- owner scope is tenant
- assistant surface is `storefront`
- environment is `staging`
- rollout scope is explicit and non-default
- runtime adoption config or operator policy is enabled
- tenant or assistant is allowlisted by trusted server-side state
- active assignment resolves through `AgenticWorkflows.Runtime.Loader`
- assigned workflow version has `validation_status` of `valid`
- assigned compiled workflow compiles without runtime errors
- compiled workflow key matches the persisted workflow key
- compiled workflow shape matches the Phase 67 supported template
- required eval gate evidence is compatible and passing for the same owner,
  assistant surface, environment, and rollout scope
- activation kill switch is not active for the target scope
- tool grants are read-only current catalog grants only
- context, memory, retrieval, and manifest policies do not expand authority

The adoption decision must be made from trusted server-side context. It must
not rely on:

- request params supplied by the browser
- widget data attributes
- localStorage or sessionStorage
- postMessage payloads
- model output
- workflow IDs supplied by a user
- tenant IDs supplied by a user
- raw prompt text

Model output can influence workflow state only after structured validation. It
can never authorize assignment-backed runtime adoption, tool access, retrieval
scope expansion, activation, rollout, approval, side effects, or tenant scope.

## Failure Behavior

Default and unmigrated traffic:

- uses static runtime
- does not require active workflow assignment lookup
- does not emit noisy runtime-adoption audit events

Explicit assignment-backed rollout traffic:

- fails closed if eligibility fails
- fails closed if active assignment is missing
- fails closed if assigned version is invalid
- fails closed if compilation fails
- fails closed if eval gate evidence is missing, failed, stale, wrong-scope,
  wrong-environment, wrong-rollout, or killed
- fails closed if the compiled shape is unsupported
- fails closed if metadata projection rejects unsafe data
- fails closed before provider calls when preflight checks fail

Public failure responses must be bounded and must not disclose private runtime
internals. Internal audit metadata may include safe public IDs, hashes, and
reason codes.

## Supported Live Template Shape

Phase 67 supports only the current `planned_tool_answer` storefront template.
Live shape validation should require expected:

- workflow key
- assistant surface
- schema refs and hashes
- prompt manifest refs and hashes
- context policy refs
- memory policy
- retrieval policy
- manifest projection policy
- eval gate policy
- node IDs
- edge IDs
- terminal node IDs
- loop caps
- timeout and budget caps
- tool grant refs
- read-only side-effect class for current catalog tools

The live shape validator must reject:

- arbitrary new nodes
- missing loop caps
- executable memory writes
- global tenant search
- approval-required tools
- side-effecting tools
- money, admin, destructive, email, support handoff, cart, checkout, order, or
  product mutation tools
- example-only runtime artifacts
- unsupported assistant surfaces
- metadata that fails artifact-safety validation

## Parity Matrix

Phase 67 parity means behavior and metadata compatibility between the current
static runtime and the assignment-backed adapter under deterministic providers.
Exact live provider wording is not a parity requirement.

Required paths:

- fast answer
- final answer
- needs clarification
- capability gap
- tool assessment
- native tool orchestration
- planner review after tool evidence
- schema failure
- unauthorized tool call
- provider failure
- cancellation
- retried final-answer resume when current static tests cover it

Required parity observations:

- assistant message result class
- public-safe failure behavior
- phase sequence
- LLM attempt count
- `workflow_phase`
- `phase_call_index`
- native tool round metadata
- structured output metadata
- workflow step lifecycle
- workflow-state snapshot behavior
- selected terminal status
- safe runtime adoption metadata
- safe graph/version/assignment identifiers for assignment-backed runs
- provider request count within `Chat.Workflow.max_provider_requests_per_turn/1`

Parity must not require:

- exact nondeterministic live provider text
- raw prompt body comparison in persisted metadata
- raw customer message storage
- raw provider request or response storage
- raw tool argument or result storage
- hidden reasoning inspection

## Safe Runtime Metadata

Allowed runtime adoption metadata includes:

- `workflow_runtime_source`
- `workflow_key`
- `workflow_public_id`
- `workflow_version_public_id`
- `assignment_public_id`
- `environment`
- `rollout_scope`
- `gate_decision_public_id`
- `eval_run_public_id`
- `graph_hash`
- `sidecar_hash`
- `compiled_hash`
- `compiler_version`
- `adoption_decision`
- `blocked_reason`
- bounded issue codes

Forbidden runtime metadata includes:

- raw prompt bodies
- raw customer messages
- raw provider requests or responses
- raw tool arguments or results
- raw retrieved content
- credentials
- tokens
- token digests
- authorization headers
- session cookies
- hidden reasoning
- private logs
- unrestricted transcript content

These rules apply to database rows, workflow artifacts, eval reports, gate
decisions, audit events, traces, telemetry, logs, LiveView assigns, rendered
HTML, JSON responses, and test fixtures.

## Observability And Audit

Phase 67 should emit safe audit metadata for explicit assignment-backed runtime
adoption decisions:

- selected
- blocked by missing assignment
- blocked by invalid version
- blocked by compile failure
- blocked by failed gate
- blocked by active kill switch
- blocked by unsupported shape
- blocked by unsafe metadata

Default static runtime traffic should not create noisy per-turn adoption audit
events. If debug logging is added, it must be disabled by default and must use
the safe metadata projection.

## Rollback

Phase 67 must support two rollback paths.

Immediate operational rollback:

- disable runtime adoption config or remove the tenant/surface/environment
  allowlist
- assignment-backed live traffic stops
- default static runtime remains available

Persisted assignment rollback:

- reassign the staging storefront surface to a prior compatible known-good
  workflow version
- require compatible passing eval evidence for the rollback target
- preserve immutable workflow versions and assignment history for audit

Historical assignment rows should be deactivated rather than deleted. Data
cleanup requires a separate retention task.

## Phase 68 Handoff

After Phase 67 is complete, later phases may consider:

- production readiness rollout for assignment-backed `planned_tool_answer`
- observation windows and rollback triggers
- live-provider evals as optional or required evidence
- percentage or cohort canaries
- organization catalog live runtime migration
- workflow library and template copy UX
- broader live graph topology support

No later phase should assume production default assignment-backed execution
until Phase 67 has completed staging validation, parity proof, and rollback
documentation.
