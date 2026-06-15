# Plan: Phase 55 Technical Namespace Rebrand

**Generated**: 2026-06-15  
**Estimated Complexity**: High / Deployment-Sensitive  
**Status**: Planned, not approved for implementation

## Overview

Phase 55 is the safe technical rename path from the current runtime identity to
the product-aligned namespace:

- Current OTP app: `chatbot_hub_ve`
- Current Elixir namespace: `ChatbotHubVe`
- Target OTP app: `agentic_assistant_platform_ve`
- Target Elixir namespace: `AgenticAssistantPlatformVe`

Phase 54 intentionally stops at the product-facing rebrand. Phase 55 should run
only after explicit approval because it changes many files, release commands,
deploy settings, database names, docs, scripts, generated asset names, and public
browser/API contracts. The implementation should preserve tenant isolation and
the read-only e-commerce behavior; it should not add new organization, widget,
RAG, Flutter, checkout, or e-commerce mutation scope.

The Phase 55 product decision is to remove old `ChatbotHub`, `Chatbot Hub`,
`chatbot_hub`, and `chv` public/runtime names rather than keeping compatibility
aliases. This is allowed only because the system is still development/staging
only. If production traffic exists before implementation starts, stop and revise
this plan.

## Prerequisites

- Phase 54 final QA is complete or intentionally paused.
- Worktree is clean and the Phase 54 commits are pushed or otherwise preserved.
- A staging rollback point exists before any deploy/service/database rename.
- Public naming policy is fixed for this phase: do not keep old public aliases;
  remove old names and update staging clients together.
- Spree Store VE staging is coordinated from
  `/home/loldlm/rails_projects/spree_store_ve` so the storefront continues to
  render the renamed widget and expose the renamed read-only integration
  contract.
- Reset only the Elixir/Phoenix staging database. Do not reset the Spree Rails
  staging database.
- No production traffic exists; if that changes before Phase 55 starts, revise
  this plan before implementation.

## Target Public Names

Use these names unless Task 1.2 records a deliberate correction before code
changes begin:

- Browser widget global: `window.AgenticAssistantPlatformVeWidget`.
- Widget event/storage prefix: `aapv:*`, for example
  `aapv:session:<scope_public_id>:<origin>`, `aapv:config:*`,
  `aapv:ui:*`, `aapv:ready`, `aapv:init`, `aapv:resize`, `aapv:viewport`,
  `aapv:page`, `aapv:visibility`, `aapv:open`, `aapv:close`, and
  `aapv:location-change`.
- Admin browser copy event: `aapv:copy`.
- Widget DOM/CSS hooks: `.aapv-*`, `#aapv-widget-root`, and
  `#aapv-widget-iframe-container`.
- Widget data attributes: keep name-neutral attributes such as
  `data-tenant-public-id`, `data-organization-public-id`,
  `data-assistant-public-id`, `data-widget-token`, `data-frame-path`,
  `data-z-index`, and `data-title`; replace old branded attributes with
  `data-platform-origin`, `data-agentic-assistant-platform-clearance-priority`,
  `data-agentic-assistant-platform-clearance-target`,
  `data-agentic-assistant-platform-clearance-selector`,
  `data-agentic-assistant-platform-protected-content`, and
  `data-agentic-assistant-platform-protected-content-selector`.
- Token prefixes: `aapv_wgt_*` for widget tokens, `aapv_int_*` for platform
  integration tokens, and `spv_aapv_*` for Spree-owned e-commerce integration
  tokens.
- E-commerce read-only contract path/header:
  `/agentic-assistant-platform/v1/*` and
  `X-Agentic-Assistant-Platform-Timestamp`.
- External smoke/env names use `AGENTIC_ASSISTANT_PLATFORM_*` and scripts such
  as `bin/agentic-assistant-platform-contract-smoke` and
  `bin/agentic-assistant-platform-widget-smoke`.

Name-neutral widget/API paths such as `/widget/v1/embed.js`,
`/widget/v1/frame`, and `/api/v1/widget/*` may remain if the implementation
confirms they do not carry old product naming. Do not create duplicate old/new
routes for old branded names.

## Rename Inventory

### Internal-Only Rename Surfaces

These can be renamed mechanically once tests and deploy commands are updated:

- OTP app and Mix project: `mix.exs`, aliases, application module, release name.
- Elixir namespaces: `ChatbotHubVe`, `ChatbotHubVeWeb`, `ChatbotHubVe.Repo`,
  contexts, schemas, workers, LiveViews, controllers, components, Mix tasks, and
  tests.
- Source and test paths: `lib/chatbot_hub_ve*`, `test/chatbot_hub_ve*`,
  fixtures, support modules, and generated static references.
- Runtime config keys: `config/*.exs`, `Application.get_env(:chatbot_hub_ve, ...)`,
  Oban config, Vault config, Sentry config, endpoint config, provider config,
  asset builder names, Tailwind names, and esbuild names.
- Release helpers: `rel/overlays/bin/*`, `Dockerfile`, release binary paths,
  `ChatbotHubVe.Release.*`, and staging `bin/chatbot_hub_ve` commands.
- Database defaults used only by local/test/staging setup:
  `chatbot_hub_ve_dev`, `chatbot_hub_ve_test*`,
  `chatbot_hub_ve_staging`, and `chatbot_hub_ve_prod`.
- Deployment identifiers when no external dependency relies on them:
  `KAMAL_SERVICE`, image names, local Docker tags, accessory names, and volume
  names.
- Docs, runbooks, examples, scripts, smoke commands, QA temp directories, and
  generated filenames that are not public browser contracts.

### Public Rename Surfaces

These are active public/staging contracts, but Phase 55 intentionally renames
them in place with no old aliases:

- Public widget global: `window.ChatbotHubVeWidget` to
  `window.AgenticAssistantPlatformVeWidget`.
- Widget storage keys and events: `chv:*` to `aapv:*`, including
  session/config/UI storage keys, parent/frame postMessage events, route-change
  events, and admin copy events.
- Widget DOM/CSS hooks: `.chv-*`, `#chv-widget-root`,
  `#chv-widget-iframe-container`, and `data-chatbot-hub-*` to the target
  `.aapv-*`, `#aapv-*`, and `data-agentic-assistant-platform-*` names.
- `data-hub-origin` to `data-platform-origin`.
- E-commerce contract path and replay header:
  `/chatbot-hub/v1/*` to `/agentic-assistant-platform/v1/*`, and
  `X-Chatbot-Hub-Timestamp` to `X-Agentic-Assistant-Platform-Timestamp`.
- Existing token prefixes and browser-facing sample values, including
  `chv_wgt_*`, `chv_int_*`, and Spree-owned `spv_chv_*`, to the `aapv_*` /
  `spv_aapv_*` prefixes.
- External smoke names and environment variables used by the Rails app or QA
  harness, such as `CHATBOT_HUB_STOREFRONT_URL`,
  `CHATBOT_HUB_ECOMMERCE_TOKEN`, `CHATBOT_HUB_CATALOG_EVENTS_TOKEN`,
  `bin/chatbot-hub-contract-smoke`, and `bin/chatbot-hub-widget-smoke`, to
  `AGENTIC_ASSISTANT_PLATFORM_*` and renamed smoke scripts.

## Sprint 1: Final Inventory And No-Compatibility Naming Freeze

**Goal**: Freeze the exact rename scope and final target names before touching
runtime names.

**Demo/Validation**:

- A checked inventory lists internal-only surfaces separately from public rename
  surfaces and cross-repo Rails surfaces.
- The plan records that old public names are removed with no compatibility
  aliases.

### Task 1.1: Capture Search Baseline

- **Location**:
  - `docs/archive/phase-55-technical-namespace-rebrand-plan.md`
- **Description**: Refresh the current search baseline with `rg` and summarize
  counts/categories rather than copying large output.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Inventory covers OTP app, module namespace, paths, release binary, deploy,
    database defaults, assets, widget contracts, integration contracts, docs,
    scripts, QA harnesses, staging runbooks, generated static assets, and Spree
    Store VE references.
- **Validation**:
  - `rg -n "chatbot_hub_ve|ChatbotHubVe|ChatbotHub|Chatbot Hub|chatbot-hub|chv:|chv-|chv_|ChatbotHubVeWidget" .`
  - `rg -n "ChatbotHub|Chatbot Hub|chatbot_hub|chatbot-hub|chv:|chv-|chv_|CHATBOT_HUB|X-Chatbot-Hub" /home/loldlm/rails_projects/spree_store_ve --glob '!log/**' --glob '!tmp/**' --glob '!node_modules/**' --glob '!vendor/bundle/**'`

**Sprint 1 baseline captured 2026-06-15**:

- Phoenix active tree scan excludes `deps/`, `_build/`, `node_modules/`,
  `priv/static/`, `docs/archive/`, `tmp/`, and `log/`.
- Phoenix total active matches: 4,778.
- Phoenix pattern counts: `chatbot_hub_ve` 295, `ChatbotHubVe` 3,935,
  `ChatbotHub` 3,935, `Chatbot Hub` 1, `chatbot-hub` 44, `chv:` 38,
  `chv-` 378, `chv_` 147, `ChatbotHubVeWidget` 13.
- Phoenix category counts: `mix.exs` 9, `config/` 86, `lib/` 2,332,
  `test/` 1,717, `assets/` 409, `rel/` 7, active `docs/` 125,
  `README.md` 7, `.qa/` 233, `Dockerfile` 1, `priv/repo/migrations/` 72.
- Spree Store VE active scan excludes `log/`, `tmp/`, `node_modules/`, and
  `vendor/bundle/`.
- Spree pattern counts: `ChatbotHub` 105, `Chatbot Hub` 82,
  `chatbot_hub` 373, `chatbot-hub` 102, `chv:` 0, `chv-` 0, `chv_` 37,
  `CHATBOT_HUB` 73, `X-Chatbot-Hub` 5.

### Task 1.2: Confirm Target Public Names

- **Location**:
  - `docs/platform-rebrand.md`
  - `docs/ecommerce-integration-contract.md`
  - `docs/architecture.md`
- **Description**: Record the no-compatibility decision and exact target names
  from this plan before code changes begin.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - The decision explicitly covers widget globals, storage keys, CSS hooks,
    postMessage events, e-commerce path/header names, token prefixes, Spree
    integration token prefixes, smoke commands, and external environment
    variables.
  - No old public aliases are planned.
- **Validation**:
  - Proofread docs.

## Sprint 2: Core OTP, Config, And Release Rename

**Goal**: Rename the OTP app and release identity while keeping a compileable
runtime. Public browser/API contract renames are handled later with Spree
coordination.

**Demo/Validation**:

- App compiles under `:agentic_assistant_platform_ve`.
- Existing tests still run with renamed application config.

### Task 2.1: Rename Mix Application Identity

- **Location**:
  - `mix.exs`
  - `config/*.exs`
  - `test/test_helper.exs`
- **Description**: Change the OTP app, application module reference, asset
  builder config names, app env keys, and test setup from
  `:chatbot_hub_ve` to `:agentic_assistant_platform_ve`.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - `Application.get_env/3` and `config/2` calls use the new app atom.
  - No widget/e-commerce public contract names change in this task.
- **Validation**:
  - `mix compile --warnings-as-errors`
  - `mix test test/chatbot_hub_ve/api_keys_test.exs`

### Task 2.2: Rename Release Helpers And Build References

- **Location**:
  - `rel/overlays/bin/`
  - `Dockerfile`
  - `config/deploy.yml`
- **Description**: Move release helper commands from `bin/chatbot_hub_ve` to
  `bin/agentic_assistant_platform_ve` and update Docker release copy paths.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - New release command works locally.
  - Old release command is removed from active docs, scripts, and runbooks.
- **Validation**:
  - `MIX_ENV=prod mix release --overwrite`
  - `./_build/prod/rel/agentic_assistant_platform_ve/bin/agentic_assistant_platform_ve eval 'IO.puts(:ok)'`

## Sprint 3: Elixir Namespace And Path Rename

**Goal**: Rename source/test modules and directories with behavior preserved.

**Demo/Validation**:

- Repo compiles with `AgenticAssistantPlatformVe` and
  `AgenticAssistantPlatformVeWeb`.
- Tests pass after mechanical module/path updates.

### Task 3.1: Rename Source Directories And Root Modules

- **Location**:
  - `lib/chatbot_hub_ve.ex`
  - `lib/chatbot_hub_ve/`
  - `lib/chatbot_hub_ve_web.ex`
  - `lib/chatbot_hub_ve_web/`
- **Description**: Move files to target paths and replace module aliases from
  `ChatbotHubVe*` to `AgenticAssistantPlatformVe*`.
- **Dependencies**: Sprint 2.
- **Acceptance Criteria**:
  - No old module namespace remains in `lib/`.
- **Validation**:
  - `mix compile --warnings-as-errors`

### Task 3.2: Rename Tests, Fixtures, And Migration Module Names

- **Location**:
  - `test/chatbot_hub_ve/`
  - `test/chatbot_hub_ve_web/`
  - `test/support/`
  - `priv/repo/migrations/`
- **Description**: Move test paths, update fixture aliases, and rename migration
  module namespaces while preserving migration timestamps and filenames unless
  a filename is purely generated from the old namespace.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Fresh test database can run migrations.
  - Historical migration timestamps remain stable.
- **Validation**:
  - `MIX_ENV=test mix ecto.reset`
  - `mix test`

## Sprint 4: Deploy, Database, And Environment Rename

**Goal**: Isolate staging/deploy/database churn from product behavior.

**Demo/Validation**:

- Staging deploy settings point at new service/image/database names.
- Elixir/Phoenix staging data handling is explicit: reset the Phoenix staging
  database and recreate the staging tenant/widget/catalog QA fixture.
- Spree Store VE staging data is not reset.

### Task 4.1: Rename Environment And Database Defaults

- **Location**:
  - `.env.staging.example`
  - `.env.production.example`
  - `config/dev.exs`
  - `config/test.exs`
  - `config/deploy.yml`
  - `docs/deployment/staging-runbook.md`
- **Description**: Update database names, env examples, credential env names,
  Kamal service/image/accessory/volume names, and staging commands.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - The runbook states that only the Phoenix staging database is reset.
  - The runbook states that the Spree Rails staging database is not reset.
  - Old secret env names are removed from active Phoenix deploy config and docs.
- **Validation**:
  - `mix test`
  - Proofread staging runbook.

### Task 4.2: Prove Release And Migration Commands

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `rel/overlays/bin/`
- **Description**: Run local release, migration, seed/bootstrap, and reset
  commands with the new binary name.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Runbook examples use new names.
  - Old names appear only in rollback notes, archived history, or explicitly
    documented historical migration/schema references.
- **Validation**:
  - `MIX_ENV=prod mix release --overwrite`
  - release `bin/... eval`, `bin/migrate`, and `bin/bootstrap` dry checks where
    local environment supports them.

## Sprint 5: Elixir Public Contract Rename

**Goal**: Replace old public widget and e-commerce contract names in the Phoenix
app without adding old-name aliases.

**Demo/Validation**:

- Phoenix widget output and API checks use the new `AgenticAssistantPlatformVe`
  / `aapv` names.
- Phoenix e-commerce outbound reads use `/agentic-assistant-platform/v1/*` and
  `X-Agentic-Assistant-Platform-Timestamp`.
- Old public names fail stale-name scans outside historical/archive references.

### Task 5.1: Widget Contract Rename

- **Location**:
  - `assets/js/widget_loader.ts`
  - `assets/js/widget_frame.ts`
  - `lib/agentic_assistant_platform_ve_web/controllers/widget/`
  - `.qa/web/tests/`
- **Description**: Rename the global, storage keys, events, DOM hooks, data
  attributes, TypeScript declarations, admin copy events, widget tests, and QA
  smoke expectations to the target names. Do not keep old names as active
  aliases.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - New snippets mount successfully.
  - Widget sessions created with new `aapv:*` storage keys recover correctly.
  - No active Phoenix/browser code references `ChatbotHubVeWidget`, `chv:*`,
    `.chv-*`, `#chv-*`, `data-chatbot-hub-*`, or `data-hub-origin`.
- **Validation**:
  - `mix test test/agentic_assistant_platform_ve_web/controllers/widget/embed_controller_test.exs`
  - `mix assets.build`
  - Widget Playwright smoke for the new snippet.
  - `rg -n "ChatbotHubVeWidget|chv:|chv-|data-chatbot-hub|data-hub-origin" assets lib test .qa --glob '!docs/archive/**'`

### Task 5.2: E-Commerce Contract Rename

- **Location**:
  - `lib/agentic_assistant_platform_ve/ecommerce/http_client.ex`
  - `lib/agentic_assistant_platform_ve_web/plugs/integration_timestamp.ex`
  - `docs/ecommerce-integration-contract.md`
  - `test/agentic_assistant_platform_ve/ecommerce/http_client_test.exs`
  - `test/agentic_assistant_platform_ve_web/plugs/integration_timestamp_test.exs`
- **Description**: Replace `/chatbot-hub/v1/*` and
  `X-Chatbot-Hub-Timestamp` with `/agentic-assistant-platform/v1/*` and
  `X-Agentic-Assistant-Platform-Timestamp`.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Phoenix outbound Spree reads target the new path/header.
  - Phoenix inbound catalog webhook replay checks require the new header.
  - Old e-commerce path/header names are not accepted unless a later production
    traffic plan explicitly reintroduces them.
- **Validation**:
  - Focused e-commerce HTTP/client and plug tests.
  - `rg -n "/chatbot-hub/v1|X-Chatbot-Hub-Timestamp|CHATBOT_HUB" lib test config docs README.md --glob '!docs/archive/**'`

## Sprint 6: Spree Store VE Staging Contract Rename

**Goal**: Update `/home/loldlm/rails_projects/spree_store_ve` so staging keeps
working with the renamed Phoenix widget and read-only e-commerce contract,
without resetting the Spree Rails staging database.

**Demo/Validation**:

- Spree storefront renders the renamed widget snippet and no old branded widget
  attributes/classes.
- Spree exposes the renamed read-only contract path for Phoenix reads.
- Spree smoke scripts and env examples use `AGENTIC_ASSISTANT_PLATFORM_*`.

### Task 6.1: Rename Rails E-Commerce Contract Surface

- **Location**:
  - `/home/loldlm/rails_projects/spree_store_ve/config/routes.rb`
  - `/home/loldlm/rails_projects/spree_store_ve/app/controllers/`
  - `/home/loldlm/rails_projects/spree_store_ve/app/services/`
  - `/home/loldlm/rails_projects/spree_store_ve/test/integration/`
- **Description**: Rename Rails API route/module/test surfaces from
  `ChatbotHub` and `/chatbot-hub/v1/*` to the Agentic Assistant Platform names.
  The old route is removed, not aliased. Keep the contract read-only.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - `bin/rails routes` shows `/agentic-assistant-platform/v1/*`.
  - `/chatbot-hub/v1/*` no longer appears in active routes or smoke scripts.
  - Authentication still uses source-owned Spree integration tokens and does not
    expose raw tokens.
- **Validation**:
  - `bin/rails test test/integration/chatbot_hub_contract_test.rb` after the
    file/classes are renamed to the target names.
  - `AGENTIC_ASSISTANT_PLATFORM_STORE_BASE_URL=http://localhost:3000 AGENTIC_ASSISTANT_PLATFORM_ECOMMERCE_TOKEN=<token> bin/agentic-assistant-platform-contract-smoke`

### Task 6.2: Rename Rails Widget Settings And Snippet

- **Location**:
  - `/home/loldlm/rails_projects/spree_store_ve/app/helpers/spree/store_ve_customer_chat_helper.rb`
  - `/home/loldlm/rails_projects/spree_store_ve/app/views/spree/shared/`
  - `/home/loldlm/rails_projects/spree_store_ve/app/views/themes/default/`
  - `/home/loldlm/rails_projects/spree_store_ve/app/views/spree/checkout/`
  - `/home/loldlm/rails_projects/spree_store_ve/app/controllers/spree/admin/`
  - `/home/loldlm/rails_projects/spree_store_ve/config/locales/`
- **Description**: Rename active Rails widget helper methods, admin settings UI,
  rendered snippet attributes, clearance/protected-content markers, and tests
  from Chatbot Hub / `chv` naming to Agentic Assistant Platform / `aapv`
  naming.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Storefront snippets use the new global/data/CSS contract expected by
    Phoenix.
  - Widget token validation accepts `aapv_wgt_*`.
  - No old active Rails views/helpers/tests render `data-chatbot-hub-*`,
    `chv_*`, or Chatbot Hub copy.
- **Validation**:
  - Focused Rails helper/model/integration tests for storefront widget settings.
  - `AGENTIC_ASSISTANT_PLATFORM_STOREFRONT_URL=http://82.39.186.26:34159 AGENTIC_ASSISTANT_PLATFORM_EXPECTED_ORIGIN=http://82.39.186.26:34160 bin/agentic-assistant-platform-widget-smoke`

### Task 6.3: Rename Rails Tokens, Env, Scripts, And Docs

- **Location**:
  - `/home/loldlm/rails_projects/spree_store_ve/app/models/spree_store_ve/`
  - `/home/loldlm/rails_projects/spree_store_ve/app/jobs/spree_store_ve/`
  - `/home/loldlm/rails_projects/spree_store_ve/lib/tasks/`
  - `/home/loldlm/rails_projects/spree_store_ve/bin/`
  - `/home/loldlm/rails_projects/spree_store_ve/config/deploy*.yml`
  - `/home/loldlm/rails_projects/spree_store_ve/.env*.example`
  - `/home/loldlm/rails_projects/spree_store_ve/docs/`
- **Description**: Rename Spree-owned integration token prefixes, catalog event
  callback env names, smoke scripts, deploy env names, rake tasks, docs, and
  tests. Do not reset the Spree staging database. If active Rails schema names
  must be renamed to remove old identifiers, use a reversible Rails migration
  with a backup handoff; otherwise document historical DB identifiers as the
  only temporary non-runtime exception.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - New Spree-owned integration tokens use `spv_aapv_*`.
  - Catalog event callbacks use `AGENTIC_ASSISTANT_PLATFORM_CATALOG_EVENTS_*`
    env names and `X-Agentic-Assistant-Platform-Timestamp`.
  - Old `CHATBOT_HUB_*`, `chatbot-hub`, `ChatbotHub`, and `chv` active names
    are removed from Rails code/docs/scripts except historical migrations,
    archives, or explicitly documented temporary DB-storage exceptions.
- **Validation**:
  - Focused Rails model/job/service tests for token auth, catalog callbacks, and
    smoke scripts.
  - `rg -n "ChatbotHub|Chatbot Hub|chatbot_hub|chatbot-hub|chv:|chv-|chv_|CHATBOT_HUB|X-Chatbot-Hub" /home/loldlm/rails_projects/spree_store_ve --glob '!log/**' --glob '!tmp/**' --glob '!node_modules/**' --glob '!vendor/bundle/**'`

## Sprint 7: Docs, Scripts, QA Harness, And Generated Assets

**Goal**: Finish references outside runtime code and prove no stale old names
remain outside archived history or documented historical storage exceptions.

**Demo/Validation**:

- README, runbooks, docs, QA scripts, smoke commands, and generated static
  assets match the target namespace.

### Task 7.1: Rename Docs And QA Commands

- **Location**:
  - `README.md`
  - `docs/`
  - `.qa/`
  - `assets/`
- **Description**: Update commands, temp directories, smoke env names, artifact
  names, and operator docs. Preserve old names only in archived history,
  rollback notes, or documented historical storage exceptions.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - Active docs do not present old runtime or public names as current names.
  - Archived phase history is either left historical or clearly excluded from
    stale-name gates.
  - Spree coordination docs point at the renamed Rails scripts and env names.
- **Validation**:
  - `rg -n "chatbot_hub_ve|ChatbotHubVe|ChatbotHub|Chatbot Hub" README.md docs .qa assets`

### Task 7.2: Regenerate Assets And Static Manifests

- **Location**:
  - `priv/static/`
  - `assets/`
- **Description**: Rebuild generated assets after any bundle-name or public
  rename changes and decide whether generated files are committed.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - Asset manifest and generated JS/CSS are consistent with repo policy.
- **Validation**:
  - `mix assets.build`
  - `git status --short`

## Sprint 8: Full QA, Staging Deploy, And Rollback Proof

**Goal**: Treat the rename as a release candidate and prove the renamed Phoenix
app and renamed Spree staging contract work together.

**Demo/Validation**:

- Local full QA passes.
- Staging deploy succeeds or rollback is documented with exact commands.
- Tenant and organization widget flows work with the renamed widget contract.

### Task 8.1: Run Full Local Gates

- **Location**:
  - Project root.
- **Description**: Run full compile, tests, assets, and browser QA after all
  rename work lands.
- **Dependencies**: Sprint 7.
- **Acceptance Criteria**:
  - No old internal or public namespace remains outside archive/history sections
    or documented historical storage exceptions.
  - Old-name tests have been removed or renamed to assert new-name behavior.
- **Validation**:
  - `mix precommit`
  - `MIX_ENV=test mix run .qa/web/support/admin_phase_54_local.exs`
  - Widget browser smoke using new `aapv` names.
  - Rails focused contract/widget smoke checks from Sprint 6.

### Task 8.2: Deploy Or Stage Rollback Drill

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `config/deploy.yml`
- **Description**: Deploy the renamed release to staging or perform a dry-run
  rollback drill if deploy is intentionally deferred.
- **Dependencies**: Task 8.1.
- **Acceptance Criteria**:
  - `/up` reports the renamed app identity or explicitly documented legacy
    rollback value.
  - Staging tenant widget and organization widget smoke tests pass with the
    renamed public contract.
  - Spree contract smoke passes against the renamed Rails route and Phoenix
    e-commerce client.
  - Rollback path is documented and tested as far as staging allows.
- **Validation**:
  - Staging `/up`
  - Tenant widget smoke
  - Organization widget smoke
  - Sanitized log scan for renamed secret-safe identifiers.

## Testing Strategy

- Use focused tests after each mechanical sprint so namespace failures are
  localized.
- Run `mix precommit` at the end of each code-changing Sprint.
- Run browser QA after widget, LiveView, asset, or deploy-command changes.
- Use explicit stale-name scans with allowlists only for archived history,
  rollback notes, historical migrations/schema dumps, or documented temporary
  storage exceptions.
- Verify tenant isolation, organization scope, token secrecy, and widget origin
  checks still pass after public rename work.
- Run focused Spree Rails tests and smoke scripts for the renamed contract
  before staging deploy.

## Potential Risks And Gotchas

- Public widget names are contracts. Phase 55 intentionally removes
  `ChatbotHubVeWidget`, `chv:*`, `.chv-*`, `data-chatbot-hub-*`, and old
  storage keys; staging snippets and saved browser sessions must be recreated
  after the Phoenix staging database reset.
- `/chatbot-hub/v1/*` and `X-Chatbot-Hub-Timestamp` are implemented by
  Spree Store VE. Rename Phoenix and Spree together; do not deploy only one side
  of this contract change to staging.
- Release/database/deploy names may be referenced outside this repo in VPS
  scripts, Docker images, Kamal state, cron/manual runbooks, or the Rails app.
- Renaming migration modules is safe only if fresh database migration is proved.
  Migration timestamps and schema behavior must remain stable.
- Generated assets under `priv/static` can retain old strings even after source
  files change; always rebuild and inspect status.
- Search scans over `docs/archive/` will find historical old names. Stale-name
  gates need an explicit archive/history policy.
- Spree Rails staging DB must not be reset. If active Rails schema/preference
  names are renamed, use reversible migrations and backup handoff; otherwise
  document old DB identifiers as temporary historical storage exceptions while
  removing old names from active routes, snippets, env, scripts, and docs.

## Rollback Plan

- Before staging deploy, record the previous commit, image tag, Kamal service,
  database name, and volume/accessory names for the Phoenix app, plus the Spree
  Store VE commit/image that matches the renamed contract.
- If compile/test failures occur, revert the current Sprint commit rather than
  mixing partial namespace changes across Sprints.
- If deploy fails before database changes, roll back to the previous image.
- If Phoenix database/service names changed, use the runbook's Phoenix staging
  reset path; do not rename volumes destructively without a backup.
- If Spree integration deploy fails, roll back the Spree image/commit rather
  than resetting the Spree staging database.
