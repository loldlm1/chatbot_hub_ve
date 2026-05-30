# Planner Execution Discipline

Use this guide when executing an implementation plan created by `$planner` or
any equivalent Sprint-based plan. This file is reusable across projects; local
project rules in `AGENTS.md` still control project-specific constraints,
security boundaries, tooling, and verification.

The plan is the execution contract. Do not treat it as background context only.
Execute Sprints in the order written unless the user explicitly changes the
order or the plan itself identifies safe independent dependencies.

## Instruction Relationship

When instructions conflict, follow the project `AGENTS.md` precedence rules. In
general:

1. Explicit user instruction for the current task controls the task.
2. Project `AGENTS.md` controls local invariants and safety rules.
3. This file controls how Sprint-based plans are executed.
4. The plan controls the intended implementation sequence.
5. Existing code conventions control local style when not otherwise specified.

This guide must not be used to override safety, security, tenant isolation,
secret-handling, or verification requirements from the local project.

## When To Create Or Revisit A Plan

Create or revisit a plan before continuing when any of these become true during
a task:

- The change crosses multiple contexts, layers, apps, packages, or public
  contracts.
- The change touches security, authentication, authorization, tenant isolation,
  token handling, browser boundaries, external provider calls, durable jobs,
  migrations, or production data.
- The implementation path becomes ambiguous after local inspection.
- A requested small change reveals hidden architectural coupling.
- The current task starts requiring more than a narrow, directly verifiable
  patch.
- Tests or code review reveal missing scope, missing dependencies, or a safer
  phased path.
- The current plan becomes stale, incomplete, unsafe, or inconsistent with local
  project rules.

For small, local, obvious changes, do not create a plan unless the user asks for
one.

## Complexity Classification

Classify the plan before implementation. Use the highest applicable complexity.

### Low Complexity

Use low complexity only when all of these are true:

- The plan has 1-2 Sprints.
- The change is local and easy to verify.
- The change does not affect public contracts or architecture.
- The change does not touch high-risk areas.

Low-complexity plans may be executed fully in one batch.

### Medium Complexity

Use medium complexity when the plan is multi-step but mostly local, such as:

- A focused feature with several implementation and test steps.
- A refactor contained within one bounded area.
- UI or API changes with clear acceptance criteria and low security impact.
- Non-critical data or configuration changes with straightforward rollback.

Medium-complexity plans may execute at most 50% of total Sprints in one batch.

### High Complexity

Use high complexity when the plan includes any of these:

- Multiple contexts, systems, or architectural layers.
- Public API changes or durable data model changes.
- Large refactors or behavior-preserving migrations.
- External integrations, background jobs, provider calls, or async workflows.
- Browser-facing contracts, widget boundaries, or cross-window protocols.
- Areas where future Sprints depend strongly on prior Sprint validation.

High-complexity plans may execute at most 33% of total Sprints in one batch,
with a practical default cap of 3 Sprints per batch. A batch of 4 Sprints is
acceptable only when those Sprints are small, contiguous, low-risk, and mostly
documentation, tests, or narrow refactors.

### Critical Or Security-Sensitive Complexity

Use critical complexity when any Sprint touches or can accidentally affect:

- Authentication, authorization, sessions, or permissions.
- Tenant isolation or cross-tenant data access.
- Token generation, token digests, credential storage, secret handling, or
  secret exposure paths.
- Logging, telemetry, error reporting, or redaction of sensitive data.
- Payment, checkout, order mutation, support handoff, or other contract
  expansion beyond explicitly planned boundaries.
- Production data migrations with locking, backfills, destructive operations, or
  rollback risk.

Critical or security-sensitive plans must be executed one Sprint per batch.

## Sprint Batch Sizing

Before editing files, select a contiguous Sprint batch. Never skip ahead.

Use these ceilings:

- Low complexity: full plan only when it has 1-2 Sprints and no high-risk areas.
- Medium complexity: at most `ceil(total_sprints * 0.50)` Sprints per batch.
- High complexity: at most `min(3, ceil(total_sprints * 0.33))` Sprints per
  batch by default.
- Critical or security-sensitive: exactly 1 Sprint per batch.

The percentage is a ceiling, not a target. Choose a smaller batch when risk,
uncertainty, dependency depth, or verification cost is high.

Examples:

- 2 Sprints, low: execute Sprints 1-2.
- 3 Sprints, medium: execute Sprints 1-2, then Sprint 3.
- 6 Sprints, medium: execute Sprints 1-3, then Sprints 4-6.
- 6 Sprints, high: execute Sprints 1-2, then 3-4, then 5-6.
- 10 Sprints, high: execute Sprints 1-3, then 4-6, then 7-9, then 10.
- 10 Sprints, high with small low-risk Sprints: Sprints 1-4 may be acceptable,
  then 5-7, then 8-10.
- Any critical/security plan: execute Sprint 1 only, verify, commit, and hand
  off before continuing.

## Execution Rules

For each selected batch:

1. Restate the selected Sprint numbers, goals, and expected validation before
   editing.
2. Confirm dependencies from prior Sprints are complete.
3. Implement only the selected contiguous Sprints.
4. Do not implement future Sprint work opportunistically unless it is strictly
   required to complete the current Sprint. If this happens, document it in the
   handoff.
5. Keep changes narrow and aligned with the plan's task paths, acceptance
   criteria, and validation steps.
6. Preserve existing public contracts unless the current Sprint explicitly
   changes them.
7. Prefer local project conventions over generic framework patterns.
8. If the plan is discovered to be wrong, incomplete, unsafe, or stale, stop
   implementation and update or request revision of the plan before continuing.

## Sprint Completion Gate

A Sprint is not complete until all of these are true:

- Its tasks are implemented or explicitly marked as deferred with a reason.
- Its acceptance criteria are satisfied.
- Its Sprint-level validation has been run, or the exact reason it could not run
  is documented.
- Relevant focused tests or checks have passed, or failures are documented with
  next actions.
- The diff has been reviewed for unrelated changes, secrets, unsafe logs,
  security regressions, and scope creep.
- A commit has been created for that Sprint when git is available and commits
  are allowed.

Do not proceed to the next Sprint until the current Sprint passes this gate.

## Commit Discipline

Prefer one commit per completed Sprint. For multi-Sprint batches, commit after
each Sprint, not only at the end of the batch.

Before committing:

- Inspect `git status` and avoid mixing unrelated user changes.
- Include only files changed for the current Sprint.
- Use a concise commit message that references the Sprint number and intent.
- Do not commit if the user explicitly forbids commits.
- Do not commit unrelated dirty worktree changes.
- If unrelated changes are present and cannot be safely separated, stop and
  report the situation instead of guessing.

Suggested commit message format:

```text
Sprint N: implement <sprint goal>
```

If the repository has no git history, git is unavailable, or commits are blocked
by the environment, document that limitation in the handoff. For plans where the
user explicitly required commits before proceeding, stop after the Sprint rather
than continuing without commits.

## Validation Discipline

Use the narrowest meaningful validation during each Sprint and the local
project's required final checks before handoff.

Validation should match the Sprint risk:

- Documentation-only: proofread changed docs and verify links/paths.
- Focused code changes: run targeted tests for changed behavior.
- Migrations: review lock/default/index/rollback implications and run migration
  checks when the environment supports them.
- Security-sensitive changes: add or update tests for authorization, tenant
  scoping, token secrecy, redaction, and unsafe logs.
- Browser-facing changes: run native tests first, then the project's browser QA
  workflow when required.

Do not replace local project verification requirements with this generic list.
If local rules require stronger verification, follow the local rules.

## Handoff After Each Batch

After completing a batch, report:

- Sprints completed.
- Files changed.
- Validation/tests run and results.
- Commit hashes created, if any.
- Deviations from the plan, if any.
- Remaining Sprints.
- Recommended next batch.
- Risks, blockers, or manual follow-up.

Default behavior: stop after each batch and wait for the next execution
instruction. Continue to the next batch automatically only when the user
explicitly asked to execute the full plan.

Even when the user asked to execute the full plan, keep Sprint order, Sprint
completion gates, validation, and one-commit-per-Sprint discipline.

## Handling Plan Problems

Stop and update or request revision of the plan when:

- A Sprint depends on work that was not planned.
- A task conflicts with project safety rules.
- Existing code makes the planned approach unsafe or unnecessarily invasive.
- The plan omits tests or validation for risky behavior.
- A later Sprint is required before an earlier Sprint can be completed.
- The implementation reveals a simpler or safer architecture that changes the
  plan materially.

When stopping, explain the exact conflict and propose the smallest safe plan
revision.

## Anti-Patterns

Avoid these behaviors:

- Executing the final objective while ignoring Sprint order.
- Skipping foundational Sprints because later work seems more useful.
- Mixing unrelated cleanup into Sprint commits.
- Creating one large final commit for many Sprints.
- Continuing after failed validation without documenting the failure.
- Expanding product contracts without an explicit Sprint and user approval.
- Using the plan as permission to bypass local security or verification rules.

## Quick Decision Table

| Situation | Default action |
| --- | --- |
| 1-2 low-risk Sprints | Execute full plan, then handoff |
| Medium plan | Execute up to 50% of Sprints, contiguous and ordered |
| High-complexity plan | Execute up to 33% of Sprints, usually max 3 |
| Security-sensitive plan | Execute 1 Sprint only |
| Plan becomes unsafe or stale | Stop and revise/request revision |
| User asks for full plan execution | Continue batch-by-batch, preserving gates and commits |
| User did not ask for full plan execution | Stop after each batch handoff |
