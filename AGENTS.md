# Agentic Assistant Platform VE — agent guide

## Start here

- Phoenix assistant/search/widget repository; private multi-tenant SaaS with
  e-commerce as its first vertical. Rails owns commerce/API/media/fiscal truth;
  Next owns the public storefront. See [architecture](docs/architecture.md).
- Inspect manifests/lockfiles, config, relevant contexts/routes/source/tests and
  `git status --short` before edits. Explicit user scope and host precedence apply.
- Main owns every deliberate write. At most two read-only leaf helpers, no
  descendants, delegated implementation, cache writes, tests or service launches.
- Local work for the accepted compatibility and agent-runtime replacement plans. No defined staging or
  production VPS: no remote access, deployment, push or merge is authorized.
  The agent-runtime replacement is authorized locally; RAG redesign, Flutter and
  commerce mutations outside separately approved native MCP remain deferred.

## Specialists and committed guidance

- `.codex/agents/explorer.toml`: `gpt-6.1-sol`, `xhigh`; reviewer: same model,
  `max`. Roles inherit provider/permissions; `.codex/config.toml` caps concurrency.
- Both roles read only matching committed skills directly:
  - Phoenix/Ecto/OTP: [.agents/skills/elixir-pro/SKILL.md](.agents/skills/elixir-pro/SKILL.md).
  - API propagation: [.agents/skills/cross-platform-contract-propagation-audit/SKILL.md](.agents/skills/cross-platform-contract-propagation-audit/SKILL.md).
  - Retrieval: [.agents/skills/rag-engineer/SKILL.md](.agents/skills/rag-engineer/SKILL.md).
  - Database: [.agents/skills/postgres-best-practices/SKILL.md](.agents/skills/postgres-best-practices/SKILL.md), then the relevant rule.
- Runtime/provider/MCP/approval/allowance/checkpoint/trace work also reads the
  project-owned [.agents/skills/agent-runtime-contracts/SKILL.md](.agents/skills/agent-runtime-contracts/SKILL.md).
- One pinned shared copy per upstream skill; provenance/hashes/licenses are in
  `.agents/skills/UPSTREAM.json` and adjacent notices. Never rewrite upstream
  bytes, duplicate discovery names, refresh automatically or install globally.
- Upstream Elixir's optional playbook is absent: use project/source guidance.
  The Postgres partial-index example resolves to `rules/query-partial-indexes.md`.
- On-demand discovery is only for a concrete uncovered gap; main owns it.
  Helpers report gaps without installations/cache writes. Missing optional
  guidance uses native tests/source and version-matched official documentation.
- Verify trusted native root/nested discovery and actual role/local-skill use;
  config parsing or daemon-wide agent listings alone do not prove activation.
  Skills never expand task authority or authorize their example dependencies.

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
- Before debugging read [operations](docs/operations.md#debugging). Use bounded,
  redacted evidence and validated debug correlation; no secrets to external tools.
  Prefer available local guidance; current technical research uses primary sources.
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
- [Workflows](docs/workflows.md): native profiles, authority, memory, traces and recovery.
- [Operations](docs/operations.md): checks, onboarding, debugging and recovery.
