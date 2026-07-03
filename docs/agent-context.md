# Agent Context Map

Use this map to choose the smallest useful project context before editing.
Reusable workflow rules live in installed Codex skills; this repo keeps only
project-specific product, security, integration, and deployment context.

## Default Context

- `AGENTS.md`: always-loaded project invariants, skill routing, verification
  expectations, and current documentation map.
- `README.md`: setup, boot, local credentials, admin bootstrap, widget setup,
  RAG/LLM local commands, and high-level architecture notes.
- `docs/architecture.md`: core boundaries, widget runtime, prompt ownership,
  data strategy, tenant scope convention, and token boundary.
- `docs/security.md`: tenant/organization isolation, token classes, admin
  operations, widget API, message data, AgentMemory, LLM, RAG, usage, and
  e-commerce contract boundaries.

## Task-Specific Context

- E-commerce integration or Spree Store VE contract work:
  `docs/ecommerce-integration-contract.md`.
- LLM provider routing, model admission, prompt/runtime evaluation, or
  OpenRouter work: `docs/llm-provider-evaluation.md`.
- Organization/tenant/assistant architecture:
  `docs/organization-tenant-model.md` and `docs/db-architecture-v1.md`.
- Agentic Workflow Builder planning and contracts:
  `docs/plans/agentic-workflow-builder-roadmap.md`,
  `docs/archive/phase-57-agentic-workflow-builder-research-contract-plan.md`,
  `docs/archive/phase-58-agentic-workflow-source-bundle-and-compiler-contract-plan.md`,
  `docs/agentic-workflow-builder-contract.md`, and
  `docs/agentic-workflow-builder-open-source-patterns.md`.
- Agentic Workflow Builder Phase 58 source-bundle/compiler contract:
  `docs/agentic-workflow-source-bundle-and-compiler-contract.md` and
  `docs/schemas/agentic-workflow-builder/`.
- Agentic Workflow Builder Phase 59 persistence/versioning/assignment contract:
  `docs/archive/phase-59-agentic-workflow-persistence-versioning-assignment-plan.md`
  and
  `docs/agentic-workflow-persistence-versioning-assignment-contract.md`.
- Agentic Workflow Builder Phase 60 schema-routing validation contract:
  `docs/archive/phase-60-agentic-workflow-schema-routing-plan.md` and
  `docs/agentic-workflow-schema-routing-contract.md`.
- Agentic Workflow Builder Phase 62 tool registry, grants, approvals, and
  side-effect classes:
  `docs/archive/phase-62-agentic-workflow-tool-registry-approvals-plan.md`
  and `docs/agentic-workflow-tool-registry-approvals-contract.md`.
- Agentic Workflow Builder Phase 64 admin builder UX, validation, preview,
  diff, activation, and rollback:
  `docs/archive/phase-64-agentic-workflow-admin-builder-ux-plan.md`.
- Agentic Workflow Builder Phase 66 eval gates, rollout metadata, kill switches,
  and regression discipline:
  `docs/agentic-workflow-evals-rollout-gates-contract.md` and
  `docs/archive/phase-66-agentic-workflow-evals-rollout-plan.md`.
- Agentic Workflow Builder Phase 67 current runtime migration, completed
  staging rollout contract, and rollback runbook:
  `docs/agentic-workflow-current-runtime-migration-contract.md` and
  `docs/archive/phase-67-agentic-workflow-current-runtime-migration-plan.md`.
  For operator bootstrap and rollback commands, also read
  `docs/deployment/staging-runbook.md`.
- Current workflow-builder source-bundle fixtures:
  `docs/diagrams/agentic-workflow-builder/planned_tool_answer.mmd`,
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.sidecar.json`,
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.compiled.example.json`,
  and
  `docs/fixtures/agentic-workflow-builder/planned_tool_answer.validation-report.example.json`.
- Product rename or namespace work: `docs/platform-rebrand.md`.
- Staging deploy, staging QA, Kamal, runtime secrets, or production smoke:
  `docs/deployment/staging-runbook.md`.
- Current roadmap status and phase links: `docs/next-integration-roadmap.md`.
- Planned Phase 56 Phoenix RAG/Search Consolidation:
  `docs/archive/phase-56-phoenix-rag-search-consolidation-plan.md`.
- Older sprint-plan execution references:
  `docs/planner-execution-discipline.md`.

## Historical Archives

`docs/archive/` contains completed phase plans and closure notes. Keep these
files tracked and present because the roadmap and later plans reference them.
They are intentionally excluded from broad default `rg` searches to avoid
context noise.

When a current plan or doc references an archived plan, read the exact path
explicitly:

```bash
sed -n '1,220p' docs/archive/phase-47-planned-tool-answer-evidence-review-and-xml-audit-plan.md
```

Search archived history intentionally with `--no-ignore`:

```bash
rg --no-ignore "Phase 47" docs/archive
```

Do not delete or untrack archived plans as part of documentation compaction.
