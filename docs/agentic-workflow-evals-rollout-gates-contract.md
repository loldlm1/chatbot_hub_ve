# Agentic Workflow Evals, Rollout Gates, And Regression Discipline Contract

Generated: 2026-07-02

This document is the Phase 66 contract for workflow-version eval evidence,
activation gates, scoped rollout metadata, kill switches, and rollback
discipline in the Agentic Workflow Builder.

Phase 66 builds on Phase 65 simulation and trace replay. Phase 65 simulation is
diagnostic by default. A simulation result becomes activation evidence only when
Phase 66 runs it through an app-managed golden task suite, evaluates expected
safe outcomes, and persists a workflow eval report and gate decision for the
specific workflow version, owner scope, assistant surface, environment, and
rollout scope.

## Scope

Phase 66 adds:

- app-managed deterministic golden task suites
- workflow-version eval reports
- per-case safe eval results
- durable activation gate decisions
- old/new comparison against the active assignment when available
- activation blocking when required eval evidence is missing, failed, stale, or
  blocked by kill switch
- rollback only to prior known-good versions
- compact admin builder gate status and eval-run controls
- safe audit metadata for eval runs, gate decisions, blocked activation,
  activation, rollback, and kill-switch changes

Phase 66 does not add:

- live-provider evals as a required activation gate
- custom operator-authored freeform eval messages
- prompt-body editing
- durable raw simulation traces
- approval-decision persistence
- side-effecting tools
- real traffic canaries, percentage rollout, or cohort routing
- default live chat migration to persisted workflow assignments
- production or staging bootstrap of `planned_tool_answer` as live runtime

Phase 67 owns any migration where live chat resolves and executes persisted
workflow assignments by default.

## Implementation Status

Phase 66 completed on 2026-07-02.

Implemented output:

- durable eval runs, eval case results, and gate decisions
- deterministic `workflow_eval.planned_tool_answer.required_v1` runner
- activation blocking for missing, failed, stale, wrong-scope, wrong
  environment, wrong-rollout, and killed gates
- old/new comparison against the active assignment when available
- rollback only to compatible prior known-good evidence
- tenant and organization admin builder eval panels
- scoped activation kill switch for owner, surface, environment, and rollout
  scope
- safe admin audit metadata for eval, gate, activation block, activation,
  rollback, and kill-switch actions

Still deferred:

- live chat migration to persisted workflow assignments
- production or staging bootstrap seed for `planned_tool_answer`
- live-provider evals as required gates
- full canary rollout with live routing
- prompt-body editing
- approval-decision persistence
- side-effecting tools

Phase 67 may now rely on persisted assignment activation requiring compatible
passing eval gate evidence, but it must still prove parity before making live
chat execute builder-managed assignments by default.

## Eval Execution Boundary

The required Phase 66 gate runner is `deterministic_shadow`.

The runner may compile a valid immutable workflow version and execute
app-managed golden tasks through the deterministic shadow runtime. It must not
call:

- live LLM providers
- live chat runtime entrypoints
- external HTTP APIs
- RAG queries
- AgentMemory writes
- Oban jobs
- catalog syncs
- real tool handlers
- e-commerce mutations
- approval handlers
- cart, checkout, order, product, support, mailer, reporting, admin CRUD, or
  money movement actions

Live-provider evals may be planned later as opt-in evidence with separate cost
caps, retry policy, provider failure taxonomy, and operator approval. They are
not a required Phase 66 activation gate.

## Golden Task Suites

Golden task suites are app-managed. The first required suite is:

```text
workflow_eval.planned_tool_answer.required_v1
```

It derives from the Phase 65 `planned_tool_answer` deterministic scenario
catalog:

- `fast_answer`
- `needs_clarification`
- `tool_assessment_success`
- `unauthorized_tool_call`
- `capability_gap`
- `schema_failure`

Each task must define:

- stable case ID and version
- required or optional status
- category
- deterministic scenario ID
- expected result status
- expected terminal status or safe reason code
- safe failure labels
- bounded budget expectation when known

Golden tasks must not include raw customer messages, raw prompts, raw provider
payloads, raw tool arguments, raw tool results, credentials, tokens, token
digests, authorization headers, hidden reasoning, or unrestricted transcript
content.

Operator-provided freeform eval input is out of scope for Phase 66. If later
phases allow custom eval cases, they need a separate authorization, redaction,
retention, review, and fixture-safety plan.

## Eval Reports

Workflow eval reports are durable safe summaries linked to immutable workflow
versions.

Allowed report metadata includes:

- owner scope type and safe owner public identifiers
- assistant surface
- environment
- rollout scope
- workflow public ID and key
- workflow version public ID and version number
- baseline assignment public ID when available
- baseline workflow version public ID when available
- suite ref and suite version
- runner and runner version
- generated time, started time, and completed time
- generated-by operator ID
- candidate graph hash, sidecar hash, compiled hash, schema hashes, prompt
  hashes, tool grant hashes, context-policy hash, and eval-policy hash when
  available
- required, optional, passed, failed, blocked, and skipped counts
- safe failure labels and reason codes
- approximate budget labels and aggregate token estimates when known
- per-case safe summaries
- old/new comparison summary

Reports must not include:

- raw prompts or prompt bodies
- raw customer messages
- raw provider requests or responses
- raw tool arguments or results
- raw simulation runtime context
- raw trace event payloads
- credentials
- tokens or token digests
- authorization headers
- hidden reasoning
- unrestricted transcript content
- private logs

All report JSON, per-case result JSON, assignment metadata, gate metadata, and
audit metadata must pass artifact-safety validation before persistence.

## Gate Decisions

An activation gate decision answers whether one workflow version can be
activated for one owner, assistant surface, environment, and rollout scope.

Supported Phase 66 decisions:

- `passed`
- `failed`
- `missing_eval`
- `stale_eval`
- `blocked_by_kill_switch`
- `disabled`
- `rollback_allowed`

A decision is `passed` only when the latest compatible eval run:

- belongs to the same owner scope
- belongs to the same workflow version
- used the required suite ref and suite version
- used the deterministic shadow runner and compatible runner version
- targets the same assistant surface, environment, and rollout scope
- matches candidate workflow hashes and policy hashes
- has all required cases passing
- is not blocked by kill-switch metadata

If no active assignment exists for the same owner, surface, environment, and
rollout scope, the gate uses absolute pass/fail thresholds only. If an active
assignment exists, the gate also records an old/new comparison against that
baseline.

Gate decisions must fail closed for cross-owner requests, unsupported runners,
unknown suite refs, stale hashes, unsafe metadata, unsupported rollout modes,
inactive owners, inactive assistants, inactive workflows, invalid versions, or
unsupported workflow shapes.

## Activation Enforcement

Activation must be enforced in the `AgenticWorkflows` context, not only in the
admin LiveViews.

Activation must be blocked when:

- the workflow version is not valid
- the eval gate policy requires a gate and no compatible passing report exists
- the latest compatible eval report failed required cases
- the eval report is stale relative to candidate hashes, suite version, runner
  version, or policy metadata
- the gate is blocked by kill switch
- owner, assistant, workflow, surface, environment, or rollout scope does not
  match

The active assignment must remain unchanged when activation is blocked.
Blocked activation errors must use safe reason codes and must not include raw
report JSON or raw artifacts.

## Rollback Policy

Rollback means reassigning the active assistant surface to a prior immutable
workflow version.

Phase 66 permits rollback only to a prior known-good version. A version is
known-good when either:

- it has a compatible passing eval run and gate decision for the target owner,
  surface, environment, and rollout scope; or
- it is linked from a prior active assignment with safe passing eval and gate
  metadata that remains compatible with the target scope.

Rollback must fail closed for unknown, invalid, inactive, cross-owner, stale,
failed, unsafe, or unsupported target versions.

## Rollout Gate And Kill Switch

Phase 66 uses rollout metadata only. Supported rollout gate modes are:

- `default_scope`
- `metadata_only`
- `disabled_by_kill_switch`

Unsupported modes such as percentage rollout, cohort rollout, canary routing,
and live traffic shadowing must fail closed until a later phase defines runtime
routing and production feedback behavior.

Future traffic canary work must add runtime routing that chooses assignments for
live requests, bounded observation windows, rollback triggers tied to production
health or feedback, and production feedback comparisons against the prior active
version. Rollout metadata alone must not route live traffic in Phase 66.

The Phase 66 kill switch blocks builder activation gates for a specific owner,
assistant surface, environment, and rollout scope. It does not stop live chat
traffic until Phase 67 or later makes persisted assignments the live execution
source.

Kill-switch metadata may include:

- status
- safe reason code
- operator ID
- timestamps
- owner scope type
- surface
- environment
- rollout scope

Phase 66 must not persist raw operator notes. If notes are needed later, store a
bounded hash or add a separate redaction plan.

## Admin Builder UI

Tenant and organization workflow builder pages should show a compact gate panel
for the selected version.

The panel may show:

- latest eval status
- gate decision
- required suite ref
- required, passed, failed, and blocked case counts
- baseline mode
- safe reason codes
- latest eval run public ID
- latest gate decision public ID
- last run time
- action to run required deterministic eval

The panel must not render raw reports, raw artifacts, prompts, transcripts,
provider payloads, tool payloads, credentials, tokens, or hidden reasoning.

LiveViews may disable or hide activation controls based on safe gate
projections, but the context must still enforce gates at activation time.

## Audit Events

Recommended safe audit events:

- `admin.agentic_workflow.eval_run`
- `admin.agentic_workflow.eval_gate`
- `admin.agentic_workflow.activation_blocked`
- `admin.agentic_workflow.kill_switch`

Existing activation and rollback audit events should include safe eval run and
gate decision public IDs after successful gated actions.

Audit metadata may include workflow public ID, workflow version public ID,
suite ref, eval run public ID, gate decision public ID, decision, status,
reason codes, surface, environment, rollout scope, owner scope type, and safe
counts.

Audit metadata must not include raw reports or forbidden data classes.

## Source-Bundle Policy

The source bundle eval gate policy must be strict metadata, not an unbounded
operator-controlled bucket.

Required Phase 66 policy fields:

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

The initial policy values for `planned_tool_answer` are:

```json
{
  "required_before_activation": true,
  "minimum_scope": "golden_tasks_for_owner_surface",
  "suite_ref": "workflow_eval.planned_tool_answer.required_v1",
  "runner": "deterministic_shadow",
  "baseline_strategy": "active_assignment_or_thresholds",
  "failure_policy": "block_activation",
  "rollback_policy": "prior_known_good_only",
  "stale_report_policy": "block_activation",
  "rollout_gate": {
    "mode": "metadata_only",
    "environment_source": "assignment_environment",
    "rollout_scope_source": "assignment_rollout_scope",
    "unsupported_modes": ["percentage", "cohort", "live_canary"]
  },
  "kill_switch": {
    "supported": true,
    "default_state": "inactive",
    "scope": "owner_surface_environment_rollout_scope",
    "reason_code_required": true,
    "store_raw_operator_notes": false
  }
}
```

## Validation Issue Codes

Phase 66 validation should use stable issue codes:

- `invalid_eval_gate_policy`
- `unknown_eval_suite_ref`
- `unsupported_eval_runner`
- `unsupported_eval_baseline_strategy`
- `unsupported_eval_failure_policy`
- `unsupported_eval_rollback_policy`
- `unsupported_eval_stale_report_policy`
- `unsupported_rollout_gate_mode`
- `unsafe_rollout_gate_metadata`
- `unsafe_kill_switch_metadata`
- `missing_required_eval_gate`

Validation messages and hints must be bounded and safe.

## Phase 67 Handoff

Phase 67 may assume:

- workflow versions can have durable deterministic eval reports
- activation can be blocked by context-owned gate decisions
- successful assignments can link to safe eval and gate public IDs
- rollback can be limited to prior known-good versions

Phase 67 must still prove current live runtime parity before making persisted
assignments the default live chat execution source.

Phase 67 runtime adoption must treat gate evidence as necessary but not
sufficient. Live chat may execute a persisted assignment only after the Phase 67
runtime migration contract also verifies the owner, assistant surface,
environment, rollout scope, workflow key, active assignment, compiled workflow
shape, kill-switch status, and safe metadata projection. Missing, failed,
stale, wrong-scope, wrong-environment, wrong-rollout, or killed gate evidence
must block assignment-backed live execution.
