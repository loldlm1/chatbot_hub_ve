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
compatibility contracts. The implementation should preserve behavior and tenant
isolation; it should not add new organization, widget, RAG, Flutter, checkout,
or e-commerce mutation scope.

## Prerequisites

- Phase 54 final QA is complete or intentionally paused.
- Worktree is clean and the Phase 54 commits are pushed or otherwise preserved.
- A staging rollback point exists before any deploy/service/database rename.
- The team confirms whether public widget/integration names are preserved
  indefinitely or introduced as aliases first and deprecated later.
- No production traffic exists; if that changes before Phase 55 starts, revise
  this plan before implementation.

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

### Public Compatibility Surfaces

These must not be renamed by replacement only. Add aliases first, prove old and
new names both work, then decide whether any old names are deprecated later:

- Tenant widget loader path: `/widget/v1/embed.js`.
- Widget iframe path: `/widget/v1/frame`.
- Public widget global: `window.ChatbotHubVeWidget`.
- Widget storage keys and events: `chv:session:*`, `chv:config:*`,
  `chv:ui:*`, `chv:ready`, `chv:init`, `chv:resize`, `chv:viewport`,
  `chv:page`, `chv:visibility`, `chv:open`, `chv:close`,
  `chv:location-change`, and admin copy events such as `chv:copy`.
- Widget DOM/CSS hooks: `.chv-*`, `#chv-widget-root`,
  `#chv-widget-iframe-container`, `data-chatbot-hub-*`, and
  `data-hub-origin`.
- E-commerce contract path and replay header:
  `/chatbot-hub/v1/*` and `X-Chatbot-Hub-Timestamp`.
- Existing token prefixes and browser-facing sample values, including tenant
  widget token prefixes such as `chv_wgt_*`.
- External smoke names and environment variables used by the Rails app or QA
  harness, such as `CHATBOT_HUB_STOREFRONT_URL` and
  `bin/chatbot-hub-widget-smoke`.

## Sprint 1: Final Inventory And Compatibility Decision

**Goal**: Freeze the exact rename scope and decide compatibility policy before
touching runtime names.

**Demo/Validation**:

- A checked inventory lists internal-only surfaces separately from public
  compatibility surfaces.
- The plan records which old public names remain as aliases.

### Task 1.1: Capture Search Baseline

- **Location**:
  - `docs/archive/phase-55-technical-namespace-rebrand-plan.md`
- **Description**: Refresh the current search baseline with `rg` and summarize
  counts/categories rather than copying large output.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Inventory covers OTP app, module namespace, paths, release binary, deploy,
    database defaults, assets, widget contracts, integration contracts, docs,
    scripts, QA harnesses, staging runbooks, and generated static assets.
- **Validation**:
  - `rg -n "chatbot_hub_ve|ChatbotHubVe|ChatbotHub|Chatbot Hub|chv:|chv-|ChatbotHubVeWidget" .`

### Task 1.2: Decide Public Alias Policy

- **Location**:
  - `docs/platform-rebrand.md`
  - `docs/ecommerce-integration-contract.md`
  - `docs/architecture.md`
- **Description**: Record whether public compatibility names are preserved
  indefinitely or receive new aliases plus a deprecation timeline.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - The decision explicitly covers widget globals, storage keys, CSS hooks,
    postMessage events, e-commerce path/header names, token prefixes, smoke
    commands, and external environment variables.
- **Validation**:
  - Proofread docs.

## Sprint 2: Core OTP, Config, And Release Rename

**Goal**: Rename the OTP app and release identity while keeping a compileable
runtime and no public browser/API contract changes.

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
  - No public widget/e-commerce contract names change in this task.
- **Validation**:
  - `mix compile --warnings-as-errors`
  - `mix test test/chatbot_hub_ve/api_keys_test.exs`

### Task 2.2: Rename Release Helpers And Build References

- **Location**:
  - `rel/overlays/bin/`
  - `Dockerfile`
  - `config/deploy.yml`
- **Description**: Move release helper commands from `bin/chatbot_hub_ve` to
  `bin/agentic_assistant_platform_ve`, update Docker release copy paths, and
  keep a temporary compatibility helper when practical for staging scripts.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - New release command works locally.
  - Old command either remains as a small wrapper or is explicitly removed only
    after runbook updates.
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
  - No old module namespace remains in `lib/` except intentionally documented
    compatibility wrappers, if any.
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
- Existing staging data handling is explicit: migrate in place, dump/restore, or
  reset from seeds.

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
  - The runbook states whether staging is reset or migrated.
  - Old secret env names are kept as fallback aliases for one deploy if needed.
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
  - Old names appear only in an explicit compatibility/rollback section.
- **Validation**:
  - `MIX_ENV=prod mix release --overwrite`
  - release `bin/... eval`, `bin/migrate`, and `bin/bootstrap` dry checks where
    local environment supports them.

## Sprint 5: Public Compatibility Aliases

**Goal**: Introduce any new public names as aliases without breaking current
tenant or organization widgets, e-commerce integrations, or QA harnesses.

**Demo/Validation**:

- Old public widget/global/storage/path/header names still work.
- New names, if introduced, work as aliases and are documented.

### Task 5.1: Widget Alias Layer

- **Location**:
  - `assets/js/widget_loader.ts`
  - `assets/js/widget_frame.ts`
  - `lib/*_web/controllers/widget/`
  - `.qa/web/tests/`
- **Description**: If new names are approved, add aliases for the global,
  storage keys, events, DOM hooks, data attributes, and smoke harness inputs.
  Do not remove `ChatbotHubVeWidget`, `chv:*`, `.chv-*`, or
  `data-chatbot-hub-*` in this Sprint.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Old snippets continue to mount and recover existing sessions.
  - New aliases are covered by characterization tests.
- **Validation**:
  - `mix test test/chatbot_hub_ve_web/controllers/widget/embed_controller_test.exs`
  - `mix assets.build`
  - Widget Playwright smoke for old and new snippets.

### Task 5.2: E-Commerce Contract Alias Layer

- **Location**:
  - `lib/*/ecommerce/http_client.ex`
  - `lib/*_web/plugs/integration_timestamp.ex`
  - `docs/ecommerce-integration-contract.md`
  - `test/chatbot_hub_ve/ecommerce/http_client_test.exs`
  - `test/chatbot_hub_ve_web/plugs/integration_timestamp_test.exs`
- **Description**: If new integration path/header names are approved, support
  them as aliases while keeping `/chatbot-hub/v1/*` and
  `X-Chatbot-Hub-Timestamp`.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Old Rails/Spree contract requests still pass.
  - New aliases pass focused tests.
- **Validation**:
  - Focused e-commerce HTTP/client and plug tests.

## Sprint 6: Docs, Scripts, QA Harness, And Generated Assets

**Goal**: Finish references outside runtime code and prove no stale internal
names remain outside explicit compatibility sections.

**Demo/Validation**:

- README, runbooks, docs, QA scripts, smoke commands, and generated static
  assets match the target namespace or documented aliases.

### Task 6.1: Rename Docs And QA Commands

- **Location**:
  - `README.md`
  - `docs/`
  - `.qa/`
  - `assets/`
- **Description**: Update commands, temp directories, smoke env names, artifact
  names, and operator docs. Preserve old names only in compatibility or history
  sections.
- **Dependencies**: Sprint 5.
- **Acceptance Criteria**:
  - Active docs do not present old runtime names as current names.
  - Archived phase history is either left historical or clearly excluded from
    stale-name gates.
- **Validation**:
  - `rg -n "chatbot_hub_ve|ChatbotHubVe|ChatbotHub|Chatbot Hub" README.md docs .qa assets`

### Task 6.2: Regenerate Assets And Static Manifests

- **Location**:
  - `priv/static/`
  - `assets/`
- **Description**: Rebuild generated assets after any bundle-name or public
  alias changes and decide whether generated files are committed.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - Asset manifest and generated JS/CSS are consistent with repo policy.
- **Validation**:
  - `mix assets.build`
  - `git status --short`

## Sprint 7: Full QA, Staging Deploy, And Rollback Proof

**Goal**: Treat the rename as a release candidate and prove old public contracts
and new technical names work together.

**Demo/Validation**:

- Local full QA passes.
- Staging deploy succeeds or rollback is documented with exact commands.
- Tenant and organization widget paths still work.

### Task 7.1: Run Full Local Gates

- **Location**:
  - Project root.
- **Description**: Run full compile, tests, assets, and browser QA after all
  rename work lands.
- **Dependencies**: Sprint 6.
- **Acceptance Criteria**:
  - No old internal namespace remains outside compatibility/history sections.
  - Public old-name compatibility tests pass.
- **Validation**:
  - `mix precommit`
  - `MIX_ENV=test mix run .qa/web/support/admin_phase_54_local.exs`
  - Widget old/new alias browser smoke.

### Task 7.2: Deploy Or Stage Rollback Drill

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - `config/deploy.yml`
- **Description**: Deploy the renamed release to staging or perform a dry-run
  rollback drill if deploy is intentionally deferred.
- **Dependencies**: Task 7.1.
- **Acceptance Criteria**:
  - `/up` reports the renamed app identity or explicitly documented legacy
    compatibility value.
  - Staging tenant widget and organization widget smoke tests pass.
  - Rollback path is documented and tested as far as staging allows.
- **Validation**:
  - Staging `/up`
  - Tenant widget smoke
  - Organization widget smoke
  - Sanitized log scan for old/new secret-safe identifiers.

## Testing Strategy

- Use focused tests after each mechanical sprint so namespace failures are
  localized.
- Run `mix precommit` at the end of each code-changing Sprint.
- Run browser QA after widget, LiveView, asset, or deploy-command changes.
- Use explicit stale-name scans with allowlists for public compatibility and
  archived history.
- Verify tenant isolation, organization scope, token secrecy, and widget origin
  checks still pass after public alias work.

## Potential Risks And Gotchas

- Public widget names are contracts. Removing `ChatbotHubVeWidget`, `chv:*`,
  `.chv-*`, `data-chatbot-hub-*`, or storage keys without aliases can break
  staging snippets and saved browser sessions.
- `/chatbot-hub/v1/*` and `X-Chatbot-Hub-Timestamp` may already be implemented
  by Rails/Spree. Rename them only by adding aliases first.
- Release/database/deploy names may be referenced outside this repo in VPS
  scripts, Docker images, Kamal state, cron/manual runbooks, or the Rails app.
- Renaming migration modules is safe only if fresh database migration is proved.
  Migration timestamps and schema behavior must remain stable.
- Generated assets under `priv/static` can retain old strings even after source
  files change; always rebuild and inspect status.
- Search scans over `docs/archive/` will find historical old names. Stale-name
  gates need an explicit archive/history policy.

## Rollback Plan

- Before staging deploy, record the previous commit, image tag, Kamal service,
  database name, and volume/accessory names.
- Keep old public aliases for at least one full staging cycle.
- If compile/test failures occur, revert the current Sprint commit rather than
  mixing partial namespace changes across Sprints.
- If deploy fails before database changes, roll back to the previous image.
- If database/service names changed, use the runbook's dump/restore or reset
  decision; do not rename volumes destructively without a backup.
