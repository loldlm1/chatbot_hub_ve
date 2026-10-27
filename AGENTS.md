# Agentic Assistant Platform VE — agent guide

## Start here

- Phoenix assistant/search/widget repository; private multi-tenant SaaS with
  e-commerce as its first vertical. Rails owns commerce/API/media/fiscal truth;
  Next owns the public storefront. See [architecture](docs/architecture.md).
- Inspect manifests/lockfiles, config, relevant contexts/routes/source/tests and
  `git status --short` before edits. Explicit user scope and host precedence apply.
- Keep source edits, builds, tests and Git integration in the user's current local
  checkout. Do not create or use an outside worktree unless the user explicitly
  requests it. Use a branch within this checkout when isolation is needed.
- Before creating a branch/worktree, after switching branches and before
  starting/resuming implementation, fetch `origin`, inspect incoming changes and
  verify that current `origin/main` is an ancestor of the working
  branch with `git merge-base --is-ancestor origin/main HEAD`. Create new branches
  from freshly fetched `origin/main`; synchronize existing branches and validate
  the result before implementation. Record the compared SHAs and repeat this
  check before publication. Preserve uncommitted work and both histories; resolve
  incompatible behavior through an explicit user decision, never an unreviewed
  blanket ours/theirs choice, destructive reset or force push. Synchronization does not
  independently authorize publication or expand the accepted scope.
- Main owns decisions, configuration, engine/browser/state, integration and release
  writes. During authorized execution only the assigned frontend may edit exact UI
  source/assets/tests; planning and other helpers remain read-only. Two helpers
  total, no descendants.
- Work within the accepted headless backend and project-role scope. Git
  integration/publication requires explicit task authorization. No defined staging
  or production VPS: remote infrastructure access and deployment are deferred.
  The accepted owner dashboard/shared-widget plan authorizes its bounded native frontend and adapters. Retrieval redesign, live merchant MCP, Flutter and commerce mutations remain deferred.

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
  Organizations group tenants through a nullable tenant foreign key; they grant
  no chat, retrieval, credential or provider inheritance.
- Use contexts/domain modules for business rules and database constraints for
  ownership/uniqueness. Review authorized migrations for locks/data/rollback;
  preserve historical migrations in the selected backend chain byte-for-byte.
  Superseded branch migrations remain in Git history, never combined with an
  incompatible chain. Use native `mix ecto.gen.migration` when authorized.
- Never expose integration/admin/provider credentials, session tokens, prompts,
  raw transcripts or provider/tool payloads in browser assigns, logs or exports.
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
- Execute only the singular native BeamWeaver assistant through the scoped provider
  bridge and shared execution guard. Retired workflow artifacts cannot execute or
  grant scope, tool authority, approvals or provider access. Same-conversation
  summaries are untrusted context and expire with their conversation; no cross-session memory.
- Legacy admin, v1 widget/organization-widget routes, LiveView sockets and legacy browser
  bundles remain retired. Only explicitly allowlisted new owner and v2 widget assets are served. Obsolete first-party browser QA is retired; protected vendor inputs remain
  disconnected as listed in operations. The v2 chat HTTP contract uses digest-derived tenant scope, exact origins and
  a separate per-conversation capability. Durable replay never starts inference.
  Parent/browser context cannot grant private scope or provider authority.
- Use native Phoenix JSON controllers/routes and existing contexts; the accepted owner dashboard adds native escaped HTML controllers, encrypted sessions and bounded adapters. No inline scripts, LiveView, React/Vite or new JavaScript runtime/bundler dependencies in Phoenix. The accepted shared widget uses the existing native TypeScript toolchain.

## Verification and maintenance

- Use meaningful failing regressions before behavior fixes, then focused checks
  and `mix precommit`. For substantial audit/hardening work run `mix quality.agent`.
  Security changes cover ownership, denied scopes, secrecy and logging boundaries.
- Browser-facing changes need bounded native browser evidence after native checks;
  use existing Playwright if historical optional QA guidance is unavailable.
- Docs-only work: proofread, verify local paths/anchors/references, compare protected
  inputs and `git diff --check`. Reuse passing checks while relevant inputs match.
  Preserve pinned third-party bytes, including documented upstream whitespace;
  verify their hashes and report inherited whitespace separately from first-party checks.
- Before debugging read [operations](docs/operations.md#debugging). Use bounded,
  redacted evidence and validated debug correlation; no secrets to external tools.
  Prefer available local guidance; current technical research uses primary sources.
- Live provider acceptance is explicit through `mix assistant.verify_live`; default tests
  perform no paid calls/model downloads. Reuse its immutable acceptance ID and cumulative
  ledger across restarts. Unknown paid cost blocks later dispatch. Acceptance authority
  is trusted server state, never an HTTP/job/model input; ordinary workers cannot claim
  that tenant's turns. Preserve current encrypted OAuth generation during recovery.
- Preserve one-commit-per-sprint/rollback gates. Failed required checks block
  advancement. Report changes, evidence and genuine limits; no inferred deployment.
- Keep exactly these six first-party narratives. Git retains deleted history;
  do not recreate archives, redirect stubs, sprint logs or a seventh context file.
  Schemas/fixtures/diagrams and third-party skills/licenses are protected inputs,
  excluded from the narrative count. Do not relocate or compact their bytes.

## Task routes

- [README](README.md): setup and entrypoints.
- [Architecture](docs/architecture.md): ownership, domain/data model, current state.
- [Commerce and security](docs/ecommerce-integration-contract.md): APIs, credentials,
  search/widget contracts, admin safety and retention.
- [Assistant execution](docs/workflows.md): native loop, tools, context, accounting and rollback.
- [Operations](docs/operations.md): checks, onboarding, debugging and recovery.

- GitHub CI is removed; repository Actions execution is disabled. Run the native
  checks documented here locally before publication. Do not add GitHub workflows
  or re-enable Actions without an explicit user request. Source pushes use local
  verification and exact remote-head receipts; they do not require hosted CI.
