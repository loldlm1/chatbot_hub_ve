# Agentic Workflow Staging Default Runtime Migration Contract

Generated: 2026-07-03

This document is the Phase 69 contract for migrating tenant storefront
`planned_tool_answer` traffic in staging from static planned workflow execution
to assignment-backed workflow execution by default.

Phase 69 treats staging as the source of truth before any future production
client or production app exists. It does not enable production runtime
adoption. A later production deployment plan must define production evidence
thresholds, deployment steps, rollback, observation windows, and client
readiness.

## Scope

Phase 69 adds:

- tenant storefront staging default runtime adoption for `planned_tool_answer`
- a distinct default rollout scope: `assignment_default`
- a safe default provisioning path for approved tenants
- a safe default assignment disable/revocation path
- default readiness evidence and operator approval metadata
- mandatory live-provider evidence for the default scope
- mandatory real widget/API smoke before and after the default flip
- safe default observation and rollback review
- static planned workflow retirement only after default evidence is accepted

Phase 69 does not add:

- production environment enablement
- organization catalog live runtime migration
- arbitrary live graph topology execution
- prompt-body editing
- browser-visible prompt bodies
- approval-decision persistence
- side-effecting tools
- cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, or money movement
- model-output authorization for runtime adoption, rollout expansion, rollback,
  activation, tool access, retrieval expansion, or tenant approval
- automatic app-startup tenant workflow provisioning

## Runtime Sources

Phase 69 recognized two runtime-adoption states during migration. Phase 70
accepted the default evidence and retired active static selection.

### Retired Static Migration Fallback

Before static retirement, unapproved, unassigned, unmigrated, disabled-default,
and unselected traffic could continue through:

```text
AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow
```

This fallback existed only while default migration was being proven. After
Phase 70 Sprint 6, disabling or unselecting runtime adoption no longer falls
back to static execution; tenant storefront `planned_tool_answer` traffic must
resolve through assignment-backed execution or fail closed with bounded public
unavailable behavior.

### Assignment Default

The target default runtime is:

```text
AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow
```

Assignment-backed default execution is selected only from trusted server-side
runtime scope and config. Once a request is selected for assignment-backed
default execution, it must fail closed if assignment, workflow version,
compiled shape, deterministic gate evidence, live-provider evidence, kill
switch, metadata safety, or readiness checks fail.

## Default Vocabulary

Use these terms consistently in docs, audit metadata, UI, and operator output:

| Term | Meaning |
| --- | --- |
| `assignment_default` | The Phase 69 staging default rollout scope for tenant storefront `planned_tool_answer`. |
| `default_ready` | Operator-approved readiness after deterministic gate, live-provider eval, default readiness seal, safe audit review, and rollback review. |
| `default_enabled` | Trusted server-side runtime config selects assignment-backed execution for the approved tenant storefront default scope. |
| `default_blocked` | Default execution is halted by missing/stale evidence, active kill switch, unsafe metadata, unsupported shape, missing assignment, disabled assignment, or rollback trigger. |
| `default_revoked` | The active `assignment_default` assignment is disabled or replaced and no longer resolves as active. |
| `static_retired` | Static `PlannedWorkflow` runtime selection has been removed after accepted default evidence and shared-engine extraction. |

## Target Scope

The Phase 69 target scope is:

- owner scope: tenant
- assistant surface: `storefront`
- environment: `staging`
- rollout scope: `assignment_default`
- workflow contract: `planned_tool_answer`

The first target is the currently approved staging tenant. Future approved
tenants may receive the same app-managed default workflow through a trusted
server-side provisioner. Provisioning must be explicit and reversible. It must
not run automatically during application startup and must not use browser
params, widget attributes, browser storage, postMessage payloads, model output,
or user-supplied workflow IDs as authority.

## Assignment Default Is Changeable

The default workflow is not hard-coded forever. Operators must be able to:

- create or verify the app-managed default assignment for an approved tenant
- replace the active default assignment with a newer compatible workflow version
- disable or revoke the default assignment without deleting immutable workflow
  versions
- set a kill switch for the tenant storefront default scope
- roll back to a prior compatible known-good workflow version only when
  compatible passing eval evidence exists

Historical assignment rows should be preserved for audit. Cleanup or retention
policy belongs in a separate retention phase.

## Selection Policy

Default runtime selection must use only trusted server-side state:

- runtime scope derived from authenticated tenant scope
- assistant public ID from trusted runtime scope
- tenant public ID from trusted runtime scope
- assistant surface from server code
- environment from server config
- rollout scope from server config
- explicit operator-managed tenant or assistant eligibility
- compatible active assignment and evidence loaded server-side

Default runtime selection must not use:

- request params supplied by the browser
- widget data attributes
- localStorage or sessionStorage
- postMessage payloads
- model output
- user-supplied workflow IDs
- user-supplied tenant IDs
- raw prompt text

Default runtime config must select no assignment-backed traffic unless
explicitly enabled. Production values must fail closed or be ignored until a
future production deployment plan exists.

## Required Evidence

Assignment-backed default readiness requires all evidence below for the same
owner, assistant surface, environment, rollout scope, workflow version, graph
hash, sidecar hash, and compiled hash:

- valid persisted workflow version
- active `assignment_default` assignment
- supported `planned_tool_answer` compiled shape
- deterministic required eval gate passed
- activation kill switch clear
- live-provider readiness eval passed for `assignment_default`
- default readiness seal recorded by an operator-controlled command
- pre-flip public widget/API smoke passed
- post-flip public widget/API smoke passed with assignment-backed metadata
- default observation threshold met
- rollback trigger evaluator returns `ready`
- safe audit and metadata review passed

Phase 68 `assignment_canary` evidence is prerequisite context only. It proves
that the workflow canary was acceptable, but it must not satisfy Phase 69
default readiness by itself. Phase 69 must regenerate or verify compatible
default-scope evidence for `assignment_default`.

Missing, failed, stale, wrong-scope, wrong-environment, wrong-rollout,
wrong-version, wrong-hash, killed, unsupported, unsafe, or unsealed evidence
must block default readiness.

## Live Provider And Widget Smoke

Live-provider readiness evals and widget smoke must use real staging LLM
attempts. They must be explicit, bounded, and operator-controlled.

Allowed live evidence includes:

- workflow public ID
- workflow version public ID
- assignment public ID
- eval run public ID
- gate decision public ID when applicable
- suite ref and version
- runner and runner version
- environment
- rollout scope
- graph hash
- sidecar hash
- compiled hash
- model route or provider identifier when safe
- started and completed timestamps
- status and conclusion
- required, passed, failed, blocked, and skipped counts
- bounded failure reason codes
- bounded token and cost estimates when already available safely

Live evidence must not include:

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

These rules apply to eval rows, report JSON, audit events, traces, telemetry,
logs, LiveView assigns, rendered HTML, JSON responses, runbooks, test fixtures,
and screenshots.

## Safe Metadata

Allowed default runtime metadata includes:

- `workflow_runtime_source`
- `workflow_key`
- `workflow_public_id`
- `workflow_version_public_id`
- `assignment_public_id`
- `environment`
- `rollout_scope`
- `gate_decision_public_id`
- `eval_run_public_id`
- `live_eval_run_public_id`
- `graph_hash`
- `sidecar_hash`
- `compiled_hash`
- `compiler_version`
- `adoption_decision`
- `default_strategy`
- `default_selection`
- `observation_status`
- `rollback_recommendation`
- `blocked_reason`
- bounded issue and trigger codes

Metadata must be projected through artifact-safety checks before persistence or
display.

## Static Runtime Retirement Gate

Static `PlannedWorkflow` must not be deleted until all Phase 69 default
evidence is accepted and assignment-backed execution no longer depends on the
static wrapper.

Phase 70 extracted the shared planner/tool/final-answer coordinator into
`AgenticAssistantPlatformVe.Chat.Runtime.PlannedToolAnswerEngine` and removed
active static runtime selection from `Chat`. Historical references may remain
in archived plans, but active runtime code and tests should not call
`Chat.Runtime.PlannedWorkflow`.

After static retirement, disabling runtime config no longer means falling back
to static execution. The safe rollback paths are assignment disable/revocation,
assignment rollback to a compatible known-good version, activation kill switch,
or bounded public failure behavior until a fixed default assignment is
available.

## Operator Readiness Checklist

Before marking the staging assignment-backed runtime as default-ready for the
current tenant storefront workflow, operators must verify:

- Phase 68 canary was accepted for the approved staging tenant.
- `assignment_default` workflow bootstrap verify-only passed or was safely
  activated.
- Deterministic required eval gate passed for the default workflow version.
- Mandatory live-provider readiness eval passed using real staging LLM
  attempts for `assignment_default`.
- Default readiness seal was recorded.
- Runtime config selects only the intended trusted tenant or assistant scope.
- Pre-flip widget/API smoke passed.
- Post-flip widget/API smoke passed and assignment-backed metadata was present.
- Default observation threshold met for the configured minimum sample.
- Rollback trigger recommendation is `ready`.
- Activation kill switch status is clear.
- Safe audit review shows no unsafe metadata findings and no forbidden data
  classes.
- Immediate rollback through runtime config disable, assignment disable, kill
  switch, or assignment rollback was documented and rehearsed.
- Static runtime retirement is attempted only after the shared engine is
  extracted and all default evidence is accepted.

## Phase 70 Handoff

If Phase 69 succeeds but static runtime retirement is intentionally stopped,
Phase 70 should finish static runtime cleanup. If Phase 69 completes static
retirement, Phase 70 may plan the next scoped runtime adoption phase, such as
production deployment planning or organization catalog migration. Those must
remain separate phases.
