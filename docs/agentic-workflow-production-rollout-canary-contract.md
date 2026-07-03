# Agentic Workflow Production Readiness And Canary Rollout Contract

Generated: 2026-07-03

This document is the Phase 68 contract for validating assignment-backed
`planned_tool_answer` execution as production-ready through staging canary
controls. The project does not yet have a production app, so staging is the
Phase 68 production-readiness target.

Phase 68 does not make persisted workflow assignments the broad default for all
staging traffic. It adds the evidence and control discipline needed before a
later phase can safely migrate tenant storefront traffic to assignment-backed
execution by default.

## Scope

Phase 68 adds:

- staging-as-production-readiness validation for tenant storefront
  `planned_tool_answer`
- mandatory live LLM attempt evidence for canary readiness
- trusted server-side canary routing
- deterministic allowlist, percentage, or cohort selection policy
- observation thresholds based on safe existing records where practical
- rollback trigger recommendations
- explicit operator review vocabulary
- safe audit and diagnostic metadata for canary decisions
- runbook steps for live eval, canary enablement, observation, and rollback

Phase 68 does not add:

- broad default assignment-backed execution
- production environment enablement before a production deployment plan exists
- organization catalog live runtime migration
- arbitrary live graph topology execution
- prompt-body editing
- browser-visible prompt bodies
- approval decision persistence
- side-effecting tools
- cart, checkout, order, product mutation, support handoff, admin CRUD, email,
  destructive actions, or money movement
- model-output authorization for runtime adoption, rollout expansion, rollback,
  activation, tool access, or retrieval expansion
- automatic rollback mutation in response to trigger evidence

## Runtime Sources

Phase 68 recognizes two runtime sources for tenant storefront
`planned_tool_answer`.

### Static Default

The broad default remains:

```text
AgenticAssistantPlatformVe.Chat.Runtime.PlannedWorkflow
```

Unselected traffic, disabled canary traffic, unsupported traffic, missing
evidence, and unmigrated tenants should continue through this runtime. Static
default traffic must not require active persisted workflow assignment lookup.

### Assignment Canary

The canary runtime remains:

```text
AgenticAssistantPlatformVe.Chat.Runtime.AssignmentBackedPlannedWorkflow
```

Assignment-backed execution is selected only when trusted server-side canary
policy selects the request and all resolver checks pass. Once a request is
selected as assignment-backed canary traffic, it must fail closed if the active
assignment, compiled version, eval evidence, kill switch, shape validation, or
metadata safety checks fail. It must not silently fall back to static runtime
after canary selection.

## Assignment Is Not Runtime Default

Activation assignment and live runtime adoption are separate concepts.

An active persisted workflow assignment means an owner/surface/environment/
rollout scope has a selected immutable workflow version. It does not by itself
mean all chat traffic uses that workflow version at runtime.

Runtime adoption is a separate trusted server-side decision. In Phase 68:

- active assignment remains required for assignment-backed canary execution
- deterministic activation gate evidence remains required
- compatible live-provider readiness evidence is required
- static runtime remains the broad default
- assignment-backed execution is selected only for explicit canary traffic

## Target Scope

The Phase 68 target scope is:

- owner scope: tenant
- assistant surface: `storefront`
- environment: `staging`
- rollout scope: explicit canary scope, for example `assignment_canary`
- workflow contract: `planned_tool_answer`

Organization catalog, admin, reporting, document, CRUD, mailer, and support
assistant runtime migration are out of scope.

## Canary Vocabulary

Use these terms consistently in docs, audit metadata, UI, and operator output:

| Term | Meaning |
| --- | --- |
| `static_default` | Unselected traffic runs through `PlannedWorkflow`. |
| `assignment_canary` | Explicitly selected traffic runs through `AssignmentBackedPlannedWorkflow`. |
| `assignment_observed` | Canary traffic has enough safe evidence for operator review. |
| `assignment_ready` | Operator-approved readiness after deterministic eval, live eval, observation, and rollback review. |
| `assignment_blocked` | Canary is halted by gate, kill switch, unsafe metadata, failed evidence, unsupported shape, or rollback trigger. |

These terms must not imply a global default flip.

## Canary Selection Policy

Canary selection must be made only from trusted server-side state:

- runtime scope derived from authenticated tenant scope
- assistant public ID from trusted runtime scope
- tenant public ID from trusted runtime scope
- assistant surface from server code
- environment from server config
- rollout scope from server config
- allowlist, percentage, or cohort config managed by operators
- compatible active assignment and evidence loaded server-side

Canary selection must not use:

- request params supplied by the browser
- widget data attributes
- localStorage or sessionStorage
- postMessage payloads
- model output
- user-supplied workflow IDs
- user-supplied tenant IDs
- raw prompt text

Percentage rollout must be deterministic. It should hash trusted tenant,
assistant, environment, rollout scope, or other server-owned cohort keys. It
must not use random per-request selection.

Default config must select no assignment-backed traffic.

## Required Evidence

Assignment-backed canary readiness requires all evidence below for the same
owner, assistant surface, environment, rollout scope, workflow version, graph
hash, sidecar hash, and compiled hash:

- valid persisted workflow version
- active assignment
- supported `planned_tool_answer` compiled shape
- deterministic required eval gate passed
- activation kill switch clear
- live-provider readiness eval passed
- observation threshold met
- rollback trigger evaluator returns `ready`
- public widget/API contract smoke passes
- safe audit and metadata review passes

Missing, failed, stale, wrong-scope, wrong-environment, wrong-rollout,
wrong-version, wrong-hash, killed, unsupported, or unsafe evidence must block
canary readiness.

## Live Provider Evidence

Live-provider readiness evals must use real LLM attempts against the staging
provider path. They must be explicit, bounded, and operator-controlled.

Live-provider evidence should include only:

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

Live-provider evidence must not include:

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

## Observation Thresholds

Phase 68 uses an operator-approved shorter staging observation window plus a
minimum sample threshold. It does not require a fixed 24-hour observation
window because the project is still in development and staging is the
production-readiness target.

Recommended initial thresholds:

- deterministic eval gate: passed
- live-provider readiness eval: passed
- assignment-backed canary turns: at least 10 by default, configurable
- unsafe metadata findings: 0
- unsupported workflow shape findings: 0
- provider request cap breaches: 0
- critical public contract regressions: 0
- active kill switch: false
- rollback trigger result: `ready`

Operators may approve a shorter staging window when sample thresholds and safe
evidence are sufficient. Before a real production app exists, raise these
thresholds in a future production deployment plan.

## Rollback Trigger Semantics

Phase 68 should evaluate rollback triggers and recommend action. It should not
automatically mutate assignments or config.

Allowed recommendations:

- `ready`
- `hold`
- `rollback_recommended`

Recommended trigger codes:

- `live_eval_failed`
- `deterministic_gate_failed`
- `active_kill_switch`
- `unsafe_runtime_metadata`
- `unsupported_workflow_shape`
- `missing_assignment`
- `provider_error_threshold_exceeded`
- `schema_failure_threshold_exceeded`
- `tool_authorization_failure`
- `provider_request_cap_exceeded`
- `public_contract_regression`

Immediate rollback remains operator controlled:

- disable `:agentic_workflow_runtime_adoption`
- remove tenant or assistant from canary selection
- set the activation kill switch
- reassign to a prior compatible known-good workflow version only when
  compatible passing eval evidence exists

## Safe Metadata

Allowed canary runtime metadata includes:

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
- `canary_strategy`
- `canary_selection`
- `observation_status`
- `rollback_recommendation`
- `blocked_reason`
- bounded issue and trigger codes

Metadata must be projected through artifact-safety checks before persistence or
display.

## Operator Readiness Checklist

Before marking the staging assignment-backed runtime as production-ready for
the current storefront workflow, operators must verify:

- Phase 67 bootstrap verified the workflow, version, assignment, deterministic
  eval run, and gate decision.
- Deterministic required eval gate passed for the same owner, assistant
  surface, environment, rollout scope, workflow version, and hashes.
- Mandatory live-provider readiness eval passed using real staging LLM attempts.
- Canary config selected only the intended trusted tenant or assistant scope.
- Observation threshold met for the configured minimum canary turn sample.
- Rollback trigger evaluator returned `ready`.
- Activation kill switch status is clear.
- Public widget smoke or API smoke passed with no critical public contract
  regression.
- Safe audit review shows no unsafe metadata findings and no forbidden data
  classes: raw prompts, raw messages, provider payloads, tool payloads,
  credentials, tokens, token digests, authorization headers, private
  screenshots, hidden reasoning, or unrestricted logs.
- Immediate rollback by disabling `:agentic_workflow_runtime_adoption` is
  documented and tested or rehearsed.
- Persisted assignment rollback target exists only if compatible known-good
  passing eval evidence exists.
- Broad default migration remains deferred to a later phase.

## Phase 69 Handoff

If Phase 68 succeeds, a later phase may plan tenant storefront assignment-backed
default migration for staging. That phase should use Phase 68 evidence and
should not mix tenant default migration with organization catalog migration,
prompt editing, approval persistence, or side-effecting tools.
