This is a Phoenix web application.

# ChatbotHubVe Agent Rules

Use this file for local project invariants. Keep reusable production-grade
Elixir/Phoenix rules in the `elixir-phoenix-production-engineering` skill, and
keep deeper architecture/security rationale in `docs/`.

## Instruction Precedence

When instructions conflict, use this order:

1. Explicit user instruction for the current task.
2. This `AGENTS.md` file.
3. Project documentation in `docs/`.
4. The `elixir-phoenix-production-engineering` skill and any narrower applicable skill.
5. Existing local code conventions.
6. General framework knowledge.

## Research And MCP Usage

Use MCPs only when local repo files, this `AGENTS.md`, project docs, and applicable
skills are insufficient for the task. Prefer the smallest useful lookup and stop
researching once the implementation decision is clear.

MCP usage order:

1. Local first: inspect existing code, tests, lockfiles, config, `docs/`, and
   nearby conventions before using networked MCPs.
2. `context7`: use for version-specific library/framework/API documentation,
   especially Phoenix, LiveView, Ecto, Oban, Req, Tailwind, and JavaScript or
   TypeScript APIs. Query the exact package or framework and ask only for the
   topic needed for the current change.
3. `tavily`: use for current or broader web research that local files and
   `context7` cannot answer, such as vendor changes, security advisories,
   compatibility notes, or comparing official integration options. Prefer
   official sources and recent primary documentation over blog posts.
4. `fetch`: use only when a specific URL is already known or a search result
   needs exact page details. Do not use it as a general search tool.
5. Stop early: after enough evidence exists to make or reject the change, proceed
   with the narrowest implementation and verification.

Token-budget rules for MCPs:

- Start with one focused query; add more only when the first result is
  insufficient or conflicting.
- Prefer package/version-aware documentation over generic examples.
- Capture only the useful facts: API names, required options, constraints,
  source URL, and short rationale. Do not paste long external excerpts into
  notes, commits, or handoffs.
- Reuse context gathered earlier in the same task instead of repeating identical
  lookups.
- If external docs conflict with local lockfiles, code, or project docs, trust
  the local project state unless the task is explicitly to upgrade or migrate.
- Avoid MCP research for purely local refactors, formatting, naming, tests that
  follow existing patterns, or project rules already covered in this file.
- For security-sensitive work involving tenants, auth, token handling, browser
  boundaries, provider calls, external HTTP, Oban jobs, or logging, verify the
  relevant local rules and use official external docs when framework or provider
  behavior is uncertain.
- Never send secrets, raw tokens, credentials, private customer data, raw
  transcripts, authorization headers, or `.env` values to MCP tools.
- Do not fetch private, localhost, internal-network, cloud-metadata, admin,
  signed, or credential-bearing URLs unless the user explicitly requests it and
  the task cannot be completed safely another way.
- In final handoffs, mention external MCP sources only when they materially
  changed the implementation decision.

## Planner Execution Discipline

When executing a plan created by `$planner` or any equivalent sprint-based
plan, treat the plan as the execution contract, not as background context.

Before implementation, read `docs/planner-execution-discipline.md` and follow
its batch sizing, Sprint order, validation, commit, and handoff rules.

Default execution policy:

- Execute Sprints strictly in the order written.
- Use contiguous Sprint batches only; never skip ahead.
- Low complexity: may execute the full plan only when it has 1-2 Sprints and no
  high-risk areas.
- Medium complexity: execute at most 50% of total Sprints per batch.
- High complexity: execute at most 33% of total Sprints per batch, usually with
  a practical cap of 3 Sprints per batch.
- Critical or security-sensitive plans: execute one Sprint per batch.
- Complete validation and create one commit per Sprint before moving forward.
- Stop after each batch and provide a handoff unless the user explicitly asked
  to execute the full plan.

Reduce batch size when work touches migrations, tenant isolation, auth, tokens,
browser security, external integrations, background jobs, public APIs, data
contracts, or large refactors.

If the plan becomes stale, unsafe, ambiguous, or incomplete during
implementation, stop and update or request revision of the plan before
continuing.

## Project Identity

- OTP app: `chatbot_hub_ve`.
- Elixir namespace: `ChatbotHubVe`.
- First vertical: e-commerce.
- Product boundary: private multi-tenant chatbot hub, not only an e-commerce app.
- API style: REST JSON v1 plus Phoenix LiveView admin.
- Database: PostgreSQL with `pgvector`, `pg_trgm`, `citext`, and `pgcrypto`.
- Durable jobs: Oban.
- External HTTP: `Req`.

## Non-Negotiable Rules

- Treat e-commerce as the first vertical, not the app boundary.
- Keep reusable hub code in core contexts and e-commerce-specific code under explicit e-commerce, catalog, or integration contexts.
- Tenant scoping is mandatory in contexts, queries, jobs, telemetry, APIs, and admin screens. Do not rely only on controllers or LiveViews for isolation.
- Never expose integration/admin tokens to browser routes, templates, LiveView assigns, logs, telemetry, or errors.
- Browser chat uses only a low-privilege widget token plus origin validation.
- Store API keys, widget tokens, integration/admin tokens, and session tokens as digests. Show raw generated tokens only once.
- Do not store permanent full transcripts by default. Use bounded redacted recent messages, summaries, ratings, usage metrics, and retrieval traces.
- Keep the first e-commerce integration contract read-only: catalog, policies, and live facts.
- Do not add cart, checkout, order mutation, product mutation, or support handoff behavior without a new contract version and plan.
- Use `Req` for external HTTP clients. Do not add `:httpoison`, `:tesla`, or `:httpc`.
- Wrap e-commerce and LLM providers behind behaviours so tests can use `Mox` or `Bypass`.
- Use Oban for durable work that touches external APIs, LLM calls, embeddings, summaries, sync, rollups, retries, or pruning.
- Do not log raw customer messages, provider prompts, provider keys, e-commerce credentials, widget tokens, integration tokens, admin tokens, or session tokens.

## Context Boundaries

Core contexts planned for this app:

- `Accounts`: internal operators and admin authentication.
- `Tenants`: tenant records, status, tiers, origins, and settings.
- `ApiKeys`: widget keys, integration/admin keys, scopes, digests, rotation, and revocation.
- `Chat`: sessions, bounded recent redacted messages, summaries, and response lifecycle.
- `LLM`: provider behaviours, routing, model catalog, usage normalization, and cost accounting.
- `RAG`: retrieval, grounding traces, and prompt context assembly.
- `Usage`: message, token, and cost events plus daily rollups.
- `Audit`: operator and security events.

E-commerce contexts planned for this app:

- `Ecommerce`: framework-neutral integration behaviours and connection settings.
- `Catalog`: derived product documents, embeddings, sync jobs, and retrieval fields.
- `EcommerceIntegrations`: adapter modules for custom e-commerce APIs, including Spree Store VE as the first example.

## Implementation Rules

- Put business rules in contexts or domain modules, not controllers, LiveViews, or templates.
- Enforce tenant ownership inside context/query functions.
- Prefer explicit scopes such as `tenant`, `current_scope`, or token-derived tenant identity over raw tenant IDs from params.
- For server-to-server APIs, infer tenant identity from token digests instead of trusting request params.
- Use database constraints for uniqueness, tenant ownership, and data integrity where practical.
- Use `mix ecto.gen.migration migration_name_using_underscores` for migrations.
- Review migrations for production data, locks, defaults, indexes, extension usage, and rollback behavior.
- Avoid new dependencies unless the task clearly needs them and the repo has no suitable existing tool.
- Keep LLM provider SDK calls, e-commerce calls, embeddings, and retries out of request/controller hot paths unless explicitly designed as synchronous.

## Browser And Admin Safety

- Browser chat receives widget-level credentials only.
- Admin and integration credentials are server-only and must not appear in rendered HTML, LiveView assigns, JavaScript payloads, telemetry metadata, error messages, or logs.
- Token generation flows must display raw tokens once, then persist only the digest and metadata.
- Origin validation is required for widget traffic.
- Rate limiting is required for public/widget-facing APIs before production use.
- Admin LiveViews must be tenant-aware and must not query unscoped records for display.

## Phoenix And Frontend Rules

- Use Phoenix 1.8 and LiveView conventions from `elixir-phoenix-production-engineering` for framework details.
- Use `typescript-production-engineering` for JavaScript/TypeScript asset work:
  widget loader/frame code, LiveView hooks, browser protocols, frontend tests,
  build tooling, browser security, state/effect cleanup, and behavior-preserving
  JS-to-TS refactors.
- LiveView templates that use the app shell must begin with `<Layouts.app flash={@flash} ...>`.
- When authenticated scopes are added, pass `current_scope` through the proper router `live_session` and into `<Layouts.app>`.
- Do not call `<.flash_group>` outside `layouts.ex`.
- Use the imported `<.icon>` component for hero icons.
- Use the imported `<.input>` component for form inputs when available.
- Preserve Tailwind v4 import syntax in `assets/css/app.css`.
- Do not use `@apply` in raw CSS.
- Use only the supported `app.js` and `app.css` bundles unless the asset pipeline is intentionally changed.
- Do not write inline `<script>` tags in templates.

### JavaScript And TypeScript Architecture

- Preserve Phoenix esbuild/Tailwind conventions unless a plan explicitly changes
  the asset pipeline.
- For the embeddable widget, preserve public contracts unless explicitly
  planned: `/widget/v1/embed.js`, `/widget/v1/frame`, bundled output filenames,
  script data attributes, `window.ChatbotHubVeWidget`, postMessage event names,
  storage keys, DOM/CSS hooks used by tests, API payloads, SSE event shapes, and
  public error codes.
- Refactor large widget files incrementally with characterization tests first,
  then extract modules around real boundaries: config parsing, postMessage
  protocol, API/SSE client, state transitions, rendering, storage, placement,
  lifecycle cleanup, and DOM effects.
- Prefer TypeScript for new or meaningfully refactored browser modules when the
  build supports it. Keep migration incremental and behavior-preserving.
- Do not introduce React, Vite, Shadow DOM, a new widget runtime, or new frontend
  dependencies unless a phase plan justifies the change and keeps the iframe
  token/origin boundary intact.
- Never log widget tokens, session IDs, raw customer messages, provider errors,
  or authorization headers from browser code.
- Validate `postMessage` origins and payload shapes at the boundary. Parent page
  data may affect layout and page context only; it must not authorize private
  data access.
- Widget code must clean up timers, abort controllers, observers, event
  listeners, pending network work, and globals on teardown.

### UI/UX Skill

- Use `premium-product-ui-builder` for browser-facing UX/UI work: LiveView admin screens, chatbot/widget UI, dashboards, forms, modals, accessibility, responsive behavior, visual polish, theming, and design-system changes.
- Keep `elixir-phoenix-production-engineering` as the Phoenix implementation authority; the UI skill adds product design, state coverage, accessibility, and theming guidance.
- Follow existing Phoenix/HEEx function components, LiveView assigns/events, imported components, Tailwind v4, DaisyUI/vendor assets, and the supported `app.js`/`app.css` bundles.
- Do not introduce React, shadcn/ui, Radix, or a new frontend runtime unless explicitly planned.
- For embeddable chatbot or e-commerce widgets, require scoped or isolated styles, mobile-safe behavior, z-index conflict handling, no exposed secrets, and explicit initialization/teardown boundaries.
- For AI/chat UI, design streaming, tool-call, retry/error, rate-limit/degraded, cancellation, and human-handoff states without expanding the read-only e-commerce contract unless a new version is planned.

## Verification

- Use the narrowest meaningful checks while developing.
- When a task is complete, run `mix precommit` unless the change is documentation-only or the environment cannot support it.
- If `mix precommit` cannot run, report the exact limitation and the command that should be run locally.
- For focused code changes, also run the relevant `mix test path/to/test_file.exs`.
- For security-sensitive changes, add or update tests covering tenant scoping, token secrecy, logging behavior, and authorization boundaries.
- For browser-facing changes to LiveView admin screens, chatbot/widget UI, templates, JS, or CSS, use `token-efficient-web-qa` after native Mix checks. Prefer project-native browser tests if added later; otherwise bootstrap the generic harness with `--package-manager npm`, URL `http://localhost:4000`, install with `npm install` plus `npx playwright install chromium`, and run a compact single-browser smoke before escalating.
- Keep browser QA output compact: pass/fail counts, failed test names, first useful error line, artifact paths, and next patch recommendations. Do not paste full DOM snapshots, traces, HTML reports, or long logs.
- Before final handoff, review the diff and call out changed files, verification, and remaining risks.

## Project Documentation

- `docs/architecture.md`: app boundaries and data strategy.
- `docs/security.md`: tenant isolation, token handling, message data, and e-commerce contract security.
- `docs/ecommerce-integration-contract.md`: read-only MVP e-commerce API contract.
- `docs/llm-provider-evaluation.md`: LLM provider routing and evaluation strategy.
- `docs/next-integration-roadmap.md`: phased roadmap for the next integration work.
- `docs/planner-execution-discipline.md`: required Sprint batching, commit, validation, and handoff rules for `$planner` execution.
