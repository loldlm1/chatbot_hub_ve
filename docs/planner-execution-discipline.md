# Planner Execution Discipline

This file is kept as a compatibility note because older archived phase plans
reference this path. Current sprint execution discipline lives in the installed
`planner` skill, the project `AGENTS.md`, and the global Codex hooks.

For new implementation plans:

- Execute sprints in the written order unless the user or plan explicitly
  changes the order.
- Validate each sprint before moving to the next.
- Create one focused commit per completed sprint when the target repo is a Git
  repo and commits are allowed.
- Keep unrelated cleanup out of sprint commits.
- Stop and revise the plan when a sprint becomes stale, unsafe, ambiguous, or
  inconsistent with project safety rules.
- For documentation-only sprints, proofread changed docs, verify referenced
  paths, and run `git diff --check`.
- For code, database, security, browser, deployment, or integration work, use
  the project `AGENTS.md` verification rules and the relevant Codex skills.

Historical plans may include older batching language or references to this
document. Treat those references as a request to follow the current planner
skill plus this short compatibility policy, not as a reason to load or recreate
the former long generic guide.
