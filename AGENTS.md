# Agentic Assistant Platform VE — agent guide

## Start here

- Phoenix assistant/search/widget repository; private multi-tenant SaaS with
  e-commerce as its first vertical. Rails owns commerce/API/media/fiscal truth;
  Next owns the public storefront. See [architecture](docs/architecture.md).
- Inspect manifests/lockfiles, config, relevant contexts/routes/source/tests and
  `git status --short` before edits. Explicit user scope and host precedence apply.
- Before creating a branch/worktree or starting/resuming implementation, fetch
  `origin` and verify that current `origin/main` is an ancestor of the working
  branch with `git merge-base --is-ancestor origin/main HEAD`. Create new branches
  from freshly fetched `origin/main`; synchronize existing branches and validate
  the result before implementation. Record the compared SHAs and repeat this
  check before publication. Preserve uncommitted work and both histories; resolve
  incompatible behavior through an explicit user decision, never a blanket
  ours/theirs choice, destructive reset or force push. Synchronization does not
  independently authorize publication or expand the accepted scope.
- Main owns decisions, configuration, engine/browser/state, integration and release
  writes. During authorized execution only the assigned frontend may edit exact UI
  source/assets/tests; planning and other helpers remain read-only. Two helpers
  total, no descendants.
- Work within the explicitly accepted compatibility, agent-runtime and project-role
  scope. Git integration/publication requires explicit task authorization. No defined
  staging or production VPS: remote infrastructure access and deployment are deferred; RAG redesign, Flutter and
  commerce mutations outside separately approved native MCP remain deferred.

## Specialists and committed guidance

- Use these project roles by exact `agent_type`; task labels do not select profiles.
  Global `explorer`/`reviewer` remain available under their original names, but are
  not additional project helper slots. Prefer the local frontend for this project
  without duplicating its UI assignment with personal `frontend`. Report an
  unavailable project role rather than silently substituting a generic role and
  claiming project-role acceptance.

| Project role | Responsibility | Model / reasoning |
| --- | --- | --- |
| `ve_phoenix_researcher` | Phoenix/domain evidence, tenancy, APIs, retrieval and workflows | `gpt-6.1-sol` / `xhigh` |
| `ve_platform_reviewer` | Independent review of any assigned helper output and main changes | `gpt-6.1-sol` / `max` |
| `ve_widget_typescript` | Browser TypeScript, async/streaming state, performance, security and cleanup | `gpt-6.1-sol` / `xhigh` |
| `ve_web_frontend` | Design, UX/accessibility and assigned Phoenix/widget UI implementation | `gpt-6.1-sol` / `xhigh` |

- Profiles live in matching `.codex/agents/<role>.toml` files. Researcher,
  TypeScript and reviewer roles and all planning consultation remain read-only.
  During authorized execution main may assign frontend exact UI source/assets/tests.
  Main retains decisions, communication, config/dependencies, Planner/engine/cache,
  browser orchestration/captures, integration and final acceptance. Wait for handback
  before editing the same files. Helpers never expand scope, spawn agents, ask the
  user, install, commit or publish. Only assigned checks whose writes fit UI scope
  may run there; main runs other checks. At most two helpers run concurrently under
  the unchanged `.codex/config.toml` cap. Provider/permissions/MCPs inherit; profile
  instructions do not create separate sandboxes. No `store()`/`functions.store` or
  persistent bookkeeping; temporary calculations stay local to one call.
- Resolve `git rev-parse --show-toplevel` first. Resolve project documents, source
  and skill paths against that Git worktree root even from a nested startup cwd;
  never change shared cwd or hardcode a checkout. Read only matching skills:
  - Phoenix/Ecto/OTP: [.agents/skills/elixir-pro/SKILL.md](.agents/skills/elixir-pro/SKILL.md).
  - API propagation: [.agents/skills/cross-platform-contract-propagation-audit/SKILL.md](.agents/skills/cross-platform-contract-propagation-audit/SKILL.md).
  - Retrieval: [.agents/skills/rag-engineer/SKILL.md](.agents/skills/rag-engineer/SKILL.md).
  - Database: [.agents/skills/postgres-best-practices/SKILL.md](.agents/skills/postgres-best-practices/SKILL.md), then the relevant rule.
  - Widget TypeScript: [.agents/skills/typescript-expert/SKILL.md](.agents/skills/typescript-expert/SKILL.md); browser security: [.agents/skills/frontend-security-coder/SKILL.md](.agents/skills/frontend-security-coder/SKILL.md).
  - General design/UX: installed `codex-agentic-stack:impeccable`; main manages its shared engine and browser state.
  - Accessibility: [.agents/skills/fixing-accessibility/SKILL.md](.agents/skills/fixing-accessibility/SKILL.md).
- Runtime/provider/MCP/approval/allowance/checkpoint/trace work also reads the
  project-owned [.agents/skills/agent-runtime-contracts/SKILL.md](.agents/skills/agent-runtime-contracts/SKILL.md).
- The researcher selects existing Phoenix/domain guidance; widget and frontend specialists
  select their matching guidance plus crossed Phoenix/contract skills. The reviewer
  can select from seven upstream skills and the project-owned runtime skill as its
  assigned concern requires; do not load all eight
  by default. Read selected SKILL.md files completely and support files only as needed.
- The reviewer checks original evidence for any delegated work when risk warrants
  it, including researcher/specialist outputs, future permitted roles and main
  implementation. Main assigns reviews for consequential/security changes,
  conflicting findings or uncertain proof; trivial lookups need no review loop.
  Main verifies findings; the reviewer never orchestrates or self-reviews recursively.
- Frontend owns visual quality as well as usability: coherent typography, palette,
  composition, hierarchy, identity, imagery and purposeful motion. For an authorized
  refresh it proposes two or three suitable directions/references and tradeoffs;
  main resolves required choices and assigns exact UI implementation scope.
  Novelty preserves readable familiar controls, brand, performance and accessibility. No aesthetic
  direction or deferred redesign is authorized by loading a skill.
- For visual work, main captures real local browser screenshots with safe data.
  Frontend and reviewer actually open relevant images through native `view_image` and
  identify images inspected, visible observations, judgment and gaps. Filenames,
  summaries and test success do not prove image inspection. Screenshots do not
  establish keyboard/screen-reader/async behavior or real-human usability. See
  [operations](docs/operations.md#project-agent-and-visual-review-checks).
- One pinned shared copy per skill; provenance/hashes/licenses are in
  `.agents/skills/UPSTREAM.json` and adjacent notices. Never rewrite upstream
  bytes, duplicate discovery names, refresh automatically or install globally.
  Upstream examples never authorize installs, tests, cache deletion, dependency/
  framework/strictness changes, new designs or weakened embedding policy. Subjective
  design scores are not empirical evidence or release gates.
- The upstream optional Elixir playbook is absent: use project/source guidance.
  The Postgres partial-index example resolves to `rules/query-partial-indexes.md`.
- On-demand discovery is only for a concrete uncovered gap; main owns it.
  Helpers report gaps without installations/cache writes. Missing optional
  guidance uses native tests/source and version-matched official documentation.
- Verify trusted native root/nested discovery, actual role/model/effort/local-skill
  use and native image opens. Nested specialist tasks must resolve and read skills
  from the correct worktree. Config parsing, self-reports or daemon-wide agent
  listings alone do not prove activation. Skills never expand task authority.

## Invariants

- Enforce tenant ownership in contexts, queries, jobs, telemetry and UI, not only
  controllers. Derive server API scope from token digests, never caller tenant IDs.
  Organization assistants retrieve only active authorized knowledge-scope tenants.
- Use contexts/domain modules for business rules and database constraints for
  ownership/uniqueness. Review authorized runtime migrations for locks/data/rollback;
  preserve historical migration bytes. Use native `mix ecto.gen.migration` when authorized.
- Never expose integration/admin/provider credentials, session tokens, prompts,
  unsanitized transcripts or provider/tool payloads in browser assigns, logs or exports.
  Authorized explicit trace expansion may show bounded first-party filtered content;
  raw content copies inherit their earliest source deadline, at most 30 days.
  The only raw-key UI exception is immediate owner creation/rotation handoff;
  never persist, flash, log or redisplay it after navigation/remount.
  API/widget tokens are digests; outbound credentials are encrypted server-side.
  Browser chat uses only its low-privilege widget token plus origin validation.
- Keep custom commerce v1 read-only. No cart/order/checkout/product mutation or
  support handoff without a new contract/version and separately authorized plan.
- Use `Req` behind behaviours; tests use Mox/Bypass. Use Oban for durable sync,
  embedding, provider, summary, pruning and retry work. Keep those calls out of
  request hot paths unless the existing contract explicitly requires them.
- Preserve exact decimal/null money and explicit `false`/zero facts. Storefront
  search remains chunks/keyword, query embeddings off, at most five public cards.
  Citation IDs never grant native cart/variant authority.
- Execute the immutable built-in native profile or return bounded unavailable.
  The legacy runtime/builder is retired. Artifacts/models/browser inputs cannot
  grant scope, tools, memory writes, approvals or provider activation.
- Preserve all public widget paths, assets, attributes, global/postMessage names,
  storage keys, DOM hooks, API/SSE shapes and error codes. Validate origins and
  payloads; parent context cannot authorize private access. Clean up timers,
  observers, listeners, abort controllers and pending work on teardown.
- Follow Phoenix 1.8/LiveView conventions: app shell starts with `Layouts.app`,
  passes `current_scope` where configured; flash groups stay in layouts. Use
  imported icon/input components, existing bundles and Tailwind v4 imports.
  No raw `@apply`, inline scripts or new React/Vite/widget runtime/dependencies.

## Verification and maintenance

- Use meaningful failing regressions before behavior fixes, then focused checks
  and `mix precommit`. For substantial audit/hardening work run `mix quality.agent`.
  Security changes cover ownership, denied scopes, secrecy and logging boundaries.
- Browser-facing changes need bounded native browser evidence after native checks;
  use existing Playwright if historical optional QA guidance is unavailable.
- Docs-only work: proofread, verify local paths/anchors/references, compare protected
  inputs and `git diff --check`. Reuse passing checks while relevant inputs match.
  Preserve pinned third-party bytes and verify hashes; report documented inherited
  whitespace separately from first-party checks.
- Before debugging read [operations](docs/operations.md#debugging). Use bounded,
  redacted evidence and validated debug correlation; no secrets to external tools.
  Prefer available local guidance; current technical research uses primary sources.
- Preserve one-commit-per-sprint/rollback gates. Failed required checks block
  advancement. Report changes, evidence and genuine limits; no inferred deployment.
- Keep exactly these six first-party narratives. Git retains deleted history;
  do not recreate archives, redirect stubs, sprint logs or a seventh context file.
  Retained schemas/fixtures/diagrams and third-party skills/licenses are protected
  inputs, excluded from the narrative count. Preserve accepted legacy retirements;
  do not restore removed assets or relocate/compact retained upstream bytes.

## Task routes

- [README](README.md): setup and entrypoints.
- [Architecture](docs/architecture.md): ownership, domain/data model, current state.
- [Commerce and security](docs/ecommerce-integration-contract.md): APIs, credentials,
  search/widget contracts, admin safety and retention.
- [Workflows](docs/workflows.md): native profiles, authority, memory, traces and recovery.
- [Operations](docs/operations.md): checks, onboarding, debugging and recovery.

- GitHub CI is removed; repository Actions execution is disabled. Run the native
  checks documented here locally before publication. Do not add GitHub workflows
  or re-enable Actions without an explicit user request. Source pushes use local
  verification and exact remote-head receipts; they do not require hosted CI.
