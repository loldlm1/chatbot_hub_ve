# AgenticAssistantPlatformVe Agent Rules

This is a Phoenix web application. Keep reusable production guidance in the
installed Codex skills; keep this file focused on project-specific invariants.

## Instruction Precedence

When instructions conflict, use this order:

1. Explicit user instruction for the current task.
2. This `AGENTS.md` file.
3. Current project docs in `docs/`.
4. Installed Codex skills and their references.
5. Existing local code conventions.
6. Official/current docs for version-sensitive behavior.

## Specialists And Shared Skills

- Native roles in `.codex/agents/`: `explorer` researches (`gpt-6.1-sol`, `xhigh`);
  `reviewer` reviews (same model, `max`). Main owns every deliberate write;
  at most two read-only leaves, no descendants. Permissions/provider are inherited.
- Known tasks read these committed skills directly; no on-demand library CLI:
  - Phoenix/Ecto/OTP: `.agents/skills/elixir-pro/SKILL.md`.
  - API/consumer contracts: `.agents/skills/cross-platform-contract-propagation-audit/SKILL.md`.
  - Retrieval: `.agents/skills/rag-engineer/SKILL.md`.
  - Database: `.agents/skills/postgres-best-practices/SKILL.md`, then relevant rules.
- Both roles share one pinned copy; read only the matching skill and needed support.
  Upstream originals/attribution are tracked; `UPSTREAM.json` records provenance.
  Local overrides belong here. No automatic upstream refresh or global install.
- Upstream missing optional examples are not prerequisites: Elixir's unbundled
  implementation playbook uses project/source guidance; Postgres's example
  `schema-partial-indexes.md` route uses bundled `rules/query-partial-indexes.md`.
- For a concrete uncovered gap, main may use on-demand discovery; helpers report
  the gap without installation/cache writes. Missing optional guidance uses native
  tests/source/version-matched official docs. No added services/models/frameworks.
- Skills never expand task authority. Keep RAG/LLM/widget redesign deferred;
  preserve chunk/keyword search, custom read-only commerce and project invariants.
- Verify trusted root/nested native loading and actual role/local-skill invocation;
  parsing or daemon-wide `codex agents` output alone does not prove activation.

## Local-First Workflow

- Inspect `mix.exs`, `mix.lock`, config, routes, contexts, schemas, LiveViews,
  components, assets, nearby code, and nearby tests before editing.
- Check `git status --short` before editing and before handoff.
- Prefer Phoenix/Ecto/OTP conventions already present in this project.
- Use local docs and installed skills before external research.
- Use `context7` for version-sensitive framework/package documentation.
- Use Codex web search for current web research when needed. Global `fetch` and
  `tavily` MCPs are disabled by default; re-enable them only when a task needs
  their specific MCP behavior.
- Never send secrets, credentials, customer data, raw transcripts, auth headers,
  private logs, or `.env` values to external tools.
- Before debugging local, staging, or production incidents, read
  `docs/agent/debugging.md` and the shared Rails-hosted protocol at
  `/home/loldlm/rails_projects/spree_store_ve/docs/observability-debugging.md`.
  Use bounded logs, `debug_session_id`, redaction, and debug bundles instead of
  raw full logs. When a bundle exists, review `manifest.json` first, then
  browser and network JSONL files, then Sentry notes, then bounded service logs.

## Project Identity

- Product name: Agentic Assistant Platform VE.
- OTP app: `agentic_assistant_platform_ve`.
- Elixir namespace: `AgenticAssistantPlatformVe`.
- First vertical: e-commerce.
- Product boundary: private multi-tenant assistant platform, not only an e-commerce app.
- API style: REST JSON v1 plus Phoenix LiveView admin.
- Database: PostgreSQL with `pgvector`, `pg_trgm`, `citext`, and `pgcrypto`.
- Durable jobs: Oban.
- External HTTP: `Req`.
- LLM integration: internal provider/router modules with fake and OpenRouter
  adapters.

## Non-Negotiable Rules

- Treat e-commerce as the first vertical, not the app boundary.
- Tenant scoping is mandatory in contexts, queries, jobs, telemetry, APIs, and
  admin screens. Do not rely only on controllers or LiveViews for isolation.
- Never expose integration/admin tokens to browser routes, templates, LiveView
  assigns, JavaScript payloads, logs, telemetry, errors, or browser storage.
- Browser chat uses only a low-privilege widget token plus origin validation.
- Store widget, integration, admin, API, and session tokens as digests. Show raw
  generated tokens only once.
- Do not store permanent full transcripts by default. Use bounded redacted
  recent messages, summaries, ratings, usage metrics, and retrieval traces.
- Keep the first e-commerce integration contract read-only: catalog, policies,
  and live facts.
- Do not add cart, checkout, order mutation, product mutation, or support
  handoff behavior without a new contract version and plan.
- Use `Req` for external HTTP clients. Do not add `:httpoison`, `:tesla`, or
  `:httpc`.
- Wrap e-commerce and LLM providers behind behaviours so tests can use `Mox` or
  `Bypass`.
- Use Oban for durable work that touches external APIs, LLM calls, embeddings,
  summaries, sync, rollups, retries, or pruning.
- Do not log raw customer messages, provider prompts, provider keys,
  e-commerce credentials, widget tokens, integration tokens, admin tokens, or
  session tokens.

## Domain Boundaries

Core contexts include `Accounts`, `Tenants`, `ApiKeys`, `Chat`, `LLM`, `RAG`,
`Usage`, and `Audit`.

E-commerce contexts include `Ecommerce`, `Catalog`, and
`EcommerceIntegrations`. Keep reusable platform code in core contexts and
e-commerce-specific code under explicit e-commerce, catalog, or integration
contexts.

Organization-level architecture groups tenants through memberships, and
organization assistants search only active knowledge-scope tenants. Preserve
tenant and organization boundaries in queries, jobs, APIs, telemetry, admin UI,
RAG, and tool orchestration.

## Implementation Rules

- Put business rules in contexts or domain modules, not controllers, LiveViews,
  or templates.
- Enforce tenant ownership inside context/query functions.
- Prefer explicit scopes such as `tenant`, `current_scope`, organization scope,
  or token-derived tenant identity over raw tenant IDs from params.
- For server-to-server APIs, infer tenant identity from token digests instead
  of trusting request params.
- Use database constraints for uniqueness, tenant ownership, and data integrity
  where practical.
- Use `mix ecto.gen.migration migration_name_using_underscores` for migrations.
- Review migrations for production data, locks, defaults, indexes, extension
  usage, backfills, and rollback behavior.
- Avoid new dependencies unless the task clearly needs them and the repo has no
  suitable existing tool.
- Keep LLM provider SDK calls, e-commerce calls, embeddings, and retries out of
  request/controller hot paths unless explicitly designed as synchronous.

## Phoenix And Frontend Rules

- Follow Phoenix 1.8 and LiveView conventions from the Phoenix skill.
- LiveView templates using the app shell must begin with
  `<Layouts.app flash={@flash} ...>`.
- When authenticated scopes are added, pass `current_scope` through the proper
  router `live_session` and into `<Layouts.app>`.
- Do not call `<.flash_group>` outside `layouts.ex`.
- Use the imported `<.icon>` component for hero icons and `<.input>` for form
  inputs when available.
- Preserve Tailwind v4 import syntax in `assets/css/app.css`; do not use
  `@apply` in raw CSS.
- Use only the supported `app.js` and `app.css` bundles unless an asset-pipeline
  change is explicitly planned.
- Do not write inline `<script>` tags in templates.

## Widget And Browser Contracts

Preserve public widget contracts unless the task explicitly changes them:

- `/widget/v1/embed.js`
- `/widget/v1/frame`
- bundled output filenames
- script data attributes
- `window.AgenticAssistantPlatformVeWidget`
- postMessage event names
- storage keys
- DOM/CSS hooks used by tests
- API payloads
- SSE event shapes
- public error codes

Do not introduce React, Vite, Shadow DOM, a new widget runtime, or new frontend
dependencies unless a phase plan justifies the change and keeps the iframe
token/origin boundary intact.

Validate `postMessage` origins and payload shapes at the boundary. Parent page
data may affect layout and page context only; it must not authorize private data
access. Widget code must clean up timers, abort controllers, observers, event
listeners, pending network work, and globals on teardown.

## Verification

- Use the narrowest meaningful checks while developing.
- For documentation-only changes, proofread changed docs, verify paths/links,
  and run `git diff --check`.
- For code changes, run the focused test first, then `mix precommit` unless the
  environment cannot support it or the change is docs-only.
- For non-trivial audits, hardening passes, or explicit full-quality work, run
  `mix quality.agent` after the normal focused checks; do not require it for
  every small change.
- For focused code changes, also run the relevant `mix test path/to/test_file.exs`.
- For security-sensitive changes, add or update tests covering tenant scoping,
  token secrecy, logging behavior, and authorization boundaries.
- For browser-facing LiveView, widget, template, JS, CSS, navigation, or form
  changes, use `token-efficient-web-qa` after native Mix checks when browser
  proof is required.
- Keep browser QA output compact: pass/fail counts, failed test names, first
  useful error line, artifact paths, and next patch recommendations.
- Before final handoff, review the diff and call out changed files,
  verification, skipped checks, and remaining risks.

## Documentation Map

- `docs/agent-context.md`: compact map for current agent-facing docs and
  historical archives.
- `docs/architecture.md`: app boundaries, runtime ownership, widget/runtime
  architecture, and data strategy.
- `docs/security.md`: tenant and organization isolation, token handling,
  message data, LLM/RAG boundaries, and e-commerce contract security.
- `docs/ecommerce-integration-contract.md`: read-only MVP e-commerce API
  contract and onboarding flow.
- `docs/llm-provider-evaluation.md`: LLM provider routing and evaluation
  strategy.
- `docs/next-integration-roadmap.md`: roadmap index with links to archived
  phase plans.
- `docs/deployment/staging-runbook.md`: staging deployment and QA runbook.
- `docs/planner-execution-discipline.md`: short compatibility note for older
  archived plans that still reference this path.
- `docs/archive/`: historical phase plans. These files remain tracked and
  present, but may be hidden from default `rg` results. When a plan or doc
  references an archive path, read it explicitly or search with `rg --no-ignore`.
