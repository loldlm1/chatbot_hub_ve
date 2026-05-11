# Plan: Phase 14 Staging Deployment And Cross-App QA

**Generated**: 2026-05-10
**Estimated Complexity**: High
**Status**: Staging Deployed - Cross-App QA Pending

## Overview

Phase 14 deploys `chatbot_hub_ve` to a staging VPS and validates the real staging e-commerce to chatbot hub integration path. This is the first phase where the hub must behave like an operated service instead of only a local Phoenix application.

The main goal is a repeatable staging deployment with safe secrets, database migrations, Oban workers, health checks, admin access, catalog sync, RAG indexing, fake LLM responses by default, staging embeddings enabled, and the Phase 13 polished widget installed in the staging e-commerce app.

This phase should prefer Kamal because the target VPS already hosts other staging apps with Docker/Kamal-style deployment. The final deployment shape must be chosen after inspecting the existing VPS topology so this app does not collide with current proxy, network, ports, or database resources.

The first staging target is intentionally simple: raw `IP:PORT` access on the existing VPS, not a domain/TLS deployment yet. That makes server-level QA faster, but it means the Phoenix production SSL behavior must be reviewed so the staging release can serve plain HTTP safely for this temporary environment.

## Implementation Result

Implemented locally for Phase 14:

- Phoenix release scripts and release helper for remote migrations/operator bootstrap.
- Docker release image configuration with Tailwind/npm asset build, release healthcheck, and writable cache for Bumblebee/EXLA.
- Production runtime URL settings for raw HTTP staging with `PHX_SCHEME` and `PHX_URL_PORT`.
- Compile-time `PHX_FORCE_SSL` gate so raw `IP:PORT` staging can disable SSL redirects without weakening the future production default.
- Kamal staging config with direct app port publishing on `34160`, GHCR registry settings, and a `pgvector/pgvector:pg16` Postgres accessory.
- Kamal secrets example, `.gitignore` safety for real secret files, staging env docs, and a deployment runbook.

The previously missing staging environment values were confirmed as available locally by the operator before deployment. Those values must be stable across deploys and should stay in `.envrc`, an ignored environment file, or a secret manager, not in tracked files.

Initial VPS deployment completed:

- `chatbot_hub_ve_staging` is running at `http://82.39.186.26:34160`.
- `/up` returns `{"status":"ok","app":"chatbot_hub_ve"}`.
- Admin root redirects to `/admin/login`.
- `chatbot-hub-ve-staging-postgres` is running as the staging Postgres accessory.
- Database migrations are up.
- The initial operator bootstrap command created or updated the configured owner operator.
- Remaining Phase 14 work is cross-app QA: tenant setup, staging e-commerce origin/token/connection, catalog sync, RAG indexing, and widget installation in the staging e-commerce app.

## Environment File Strategy

Keep staging and future production deployment values physically and operationally separate:

- Treat `.envrc` as the active local loader only. It remains untracked and should source exactly one target environment at a time.
- Preferred private files:
  - `.env.staging` for the current raw `IP:PORT` staging deployment.
  - `.env.production` when a production deployment phase exists.
- In `.envrc`, load only one environment file, for example `source_env .env.staging` while deploying staging. Do not source staging and production values in the same shell.
- Keep tracked examples as executable-looking templates:
  - `.envrc.example` shows the minimal active loader.
  - `.env.staging.example` shows the full staging deploy shell shape.
  - `.env.production.example` shows the future production shell shape without reusing staging secrets.
- Keep Kamal destination secret files separate:
  - `.kamal/secrets.staging`
  - `.kamal/secrets.production`
- Commit only `.example` files. Never commit real `SECRET_KEY_BASE`, `TOKEN_DIGEST_SECRET`, database passwords, registry tokens, OpenRouter keys, e-commerce tokens, widget tokens, or admin passwords.
- Production must use its own `SECRET_KEY_BASE`, `TOKEN_DIGEST_SECRET`, `DATABASE_URL`, database password, provider keys, e-commerce credentials, host, scheme, and deploy service identity. Do not promote staging secrets into production.
- The registry token can technically be shared if it is intentionally scoped, but a separate least-privilege production registry token is preferred.
- The current Phase 14 files are staging-first. A later production deploy phase should add an explicit production destination/config instead of reusing the staging raw-port setup with production secrets.

## QA Environment Policy

After the staging deployment is working, browser/runtime QA should target staging by default because this local environment is slow for full app runs. Local execution should be limited to narrow checks that are still useful before deploy, such as docs review, formatting, compile/test checks for code changes, Kamal config validation, Docker build validation, or focused commands needed to debug a specific failure.

For future UI/widget/admin QA requests, use staging as the primary browser target unless the user explicitly asks for local QA or the issue cannot be reproduced on staging.

## Current Context

- Phase 13 is complete and archived.
- `docs/next-integration-roadmap.md` marks Phase 14 as the next phase.
- The repo currently has no `Dockerfile`, `.dockerignore`, Kamal config, compose config, or tracked Playwright QA harness.
- Production runtime config already expects:
  - `DATABASE_URL`
  - `SECRET_KEY_BASE`
  - `TOKEN_DIGEST_SECRET`
  - `PHX_HOST`
  - optional `PORT`, `POOL_SIZE`, `ECTO_IPV6`, `DNS_CLUSTER_QUERY`
  - optional `OPENROUTER_API_KEY`
  - optional RAG embedding settings
  - optional e-commerce runtime tokens such as `SPREE_STORE_TOKEN`
- `mix assets.deploy` already builds app CSS, widget CSS, and JS bundles.
- `mix precommit` remains the local completion gate.
- `token-efficient-web-qa` is available from the local skill path and should be used for compact browser smoke checks in this phase.
- Confirmed staging hub target is raw `IP:PORT` on the existing VPS.
- Confirmed staging e-commerce origin is `http://82.39.186.26:34159`.
- Confirmed LLM mode for first staging QA is fake provider by default.
- Confirmed embeddings should run on staging because product retrieval quality is part of QA.
- Confirmed `admin@82.39.186.26` can access Docker and belongs to the `sudo` and `docker` groups.
- Existing Spree staging containers use GHCR under `ghcr.io/loldlm1/spree_store_ve`.
- Existing Kamal proxy publishes Spree staging on host ports `34159` and `34443`.
- Local `.envrc` now provides loaded Kamal registry/server/user/password variables.
- The operator has confirmed the previously missing staging secrets are now set locally.
- Confirmed hub-specific Kamal app values:
  - `KAMAL_IMAGE=loldlm1/chatbot_hub_ve`
  - `KAMAL_SERVICE=chatbot_hub_ve_staging`

## VPS Inspection Snapshot

Observed non-invasive server state:

- Hostname: `tradingsniperpanel`.
- Hardware: 3 vCPU, 7.7 GiB RAM, 8 GiB swap, 49 GiB root disk.
- Disk is tight for image-heavy deploys and should be watched during staging rollout.
- SSH users tested: `admin` and `root`.
- `admin` has Docker access and can inspect containers.
- Docker network `kamal` already exists.
- Running staging containers include:
  - `spree_store_ve_staging` web container from `ghcr.io/loldlm1/spree_store_ve`.
  - `spree-store-ve-staging-postgres` using `pgvector/pgvector:pg16`.
  - `spree-store-ve-staging-search`.
  - `kamal-proxy` using `basecamp/kamal-proxy:v0.9.0`.
- Host ports currently in use include `80`, `443`, `34159`, and `34443`.
- Recommended first hub HTTP port: `34160`, pending final deploy config validation.
- Recommended reserved hub HTTPS/proxy port if needed later: `34444`.

## Container Resource Plan

Phase 14 staging uses a shared VPS, not dedicated per-container hardware. No hard Docker CPU or memory limits are set in the initial Kamal config. Containers can use available host resources, while runtime settings keep the hub conservative:

- `chatbot_hub_ve_staging` web: one Phoenix release node, direct host port `34160`, `POOL_SIZE=5`, fake LLM by default, local Bumblebee embeddings enabled for QA.
- `chatbot-hub-ve-staging-postgres`: one `pgvector/pgvector:pg16` accessory, dedicated Docker volume, staging-only database.
- Existing Spree staging web/Postgres/search and Kamal proxy remain on the same host.

Operational budget for staging QA:

- Hub web should normally stay under about 1.5-2.5 GiB RAM, with first embedding model load allowed to spike.
- Hub Postgres should normally stay under about 512 MiB-1 GiB for staging catalog/RAG QA.
- The host must keep enough headroom for Spree staging, Docker, SSH, OS services, and swap.

Production resource sizing is intentionally deferred. It should not reuse this shared raw-port staging shape. The production phase should choose a dedicated host or explicit container limits after deciding traffic expectations, real LLM mode, Oban concurrency, database placement, and whether embeddings run in the web release or a separate worker.

## Key Decisions To Preserve

- Do not commit real secrets, VPS credentials, registry credentials, app tokens, OpenRouter keys, or e-commerce runtime tokens.
- Keep staging and production secrets in separate ignored environment/secret files. Never use one shell session that mixes both target environments.
- Do not reuse staging `SECRET_KEY_BASE`, `TOKEN_DIGEST_SECRET`, database credentials, provider keys, or e-commerce credentials for production.
- The public VPS IP may appear in this plan because it is required for raw `IP:PORT` staging, but real secrets, tokens, and passwords must never be committed.
- Prefer SSH/deploy operations through the safer `admin` user if it has enough access; use `root` only for server setup tasks that require it.
- Prefer Kamal first, after inspecting the VPS. Use another Docker-based approach only if Kamal would add avoidable complexity for this raw-port staging target.
- Use a Kamal accessory Postgres for staging if it fits the VPS topology. This keeps the database deploy repeatable and leaves a cleaner path to move Postgres to a dedicated server later.
- Use GHCR as the registry, matching the existing Spree deployment style. Recommended image namespace: `ghcr.io/loldlm1/chatbot_hub_ve`.
- Use production Phoenix releases or release-style Docker images; do not run staging through `mix phx.server`.
- Run migrations intentionally as a deployment step, not automatically inside every web container boot unless the deploy strategy explicitly controls single-run execution.
- Keep Oban enabled for staging with one app instance first, then revisit queue scaling later.
- Use fake LLM responses by default for staging deployment smoke. Run real OpenRouter only as a later controlled smoke when explicitly enabled.
- Enable local embeddings on staging, but size the embedding worker/concurrency conservatively after checking VPS CPU/RAM.
- Do not commit a Playwright harness for this phase. Generate the `token-efficient-web-qa` harness outside the repo, or in an ignored temporary path, when QA is run.
- Keep admin/integration credentials server-only.
- Keep browser chat limited to widget token plus origin validation.
- Keep the e-commerce contract read-only.
- Use the polished iframe widget from Phase 13 for real storefront QA.

## Non-Goals

- No production launch.
- No autoscaling, multi-node clustering, or blue/green deployment requirement yet.
- No tenant billing, usage dashboards, or observability expansion beyond staging readiness notes.
- No cart, checkout, order mutation, product mutation, or support handoff behavior.
- No new frontend runtime.
- No storing raw e-commerce integration credentials in the database.
- No real secrets in repo, screenshots, QA artifacts, logs, or committed config.

## Prerequisites

- Confirm SSH access to the staging VPS from the operator machine.
- Use `admin@82.39.186.26` for deploy operations by default; use `root@82.39.186.26` only if a setup step requires elevated access beyond the `admin` user.
- Use `34160` as the preferred hub staging HTTP port unless final Kamal/proxy validation discovers a conflict.
- Confirm no DNS/TLS is required for the first staging run; raw HTTP `IP:PORT` is expected.
- Confirm the current VPS deployment topology:
  - Kamal version and config style used by existing apps.
  - Docker networks and container naming conventions.
  - Reverse proxy/TLS layer.
  - Existing exposed ports.
  - Current Postgres strategy.
  - Registry access pattern.
- Confirm the staging e-commerce URL remains `http://82.39.186.26:34159`.
- Confirm local `KAMAL_REGISTRY_USERNAME`, `KAMAL_REGISTRY_PASSWORD`, and `KAMAL_REGISTRY_SERVER` remain loaded before deploy.
- Use confirmed hub-specific `KAMAL_IMAGE` and `KAMAL_SERVICE` values before deploy.
- Confirm the active shell has sourced the staging environment only, not future production values.
- Confirm the raw hub port can be opened on firewall/security rules if needed.

## Sprint 1: Deployment Discovery And Safety Baseline

**Goal**: Understand the VPS and existing deployments before adding files or running remote changes.

**Demo/Validation**:

- A short deployment discovery note exists with the chosen deployment shape.
- Port/proxy/database/registry assumptions are explicit.
- No remote changes are made before the plan is confirmed.

### Task 1.1: Inspect Existing VPS Deployment Shape

- **Location**:
  - local notes only or `docs/deployment/staging-runbook.md` if committed later
- **Description**: Inspect the VPS to identify current Docker, Kamal, proxy, host port, network, firewall, and database conventions.
- **Dependencies**: SSH access.
- **Acceptance Criteria**:
  - Current container list and proxy pattern are understood.
  - Existing app names/networks/ports are recorded without exposing secrets.
  - A free hub staging port is selected; recommended first choice is `34160`.
  - The preferred SSH user is confirmed as `admin`.
  - The hub staging app name is chosen to avoid collisions.
  - The deployment approach is confirmed as Kamal-first or fallback Docker.
- **Validation**:
  - Manual review of sanitized notes.

### Task 1.2: Verify Current Official Deployment Docs

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - implementation notes in the PR/commit
- **Description**: Before implementation, verify current Phoenix release, Docker, and Kamal docs so generated files match the current tools.
- **Dependencies**: Task 1.1.
- **Acceptance Criteria**:
  - Phoenix release/container tasks match the installed Phoenix version.
  - Kamal commands/config match the installed Kamal version or the version selected for this app.
  - Any version-specific choices are documented.
- **Validation**:
  - Doc/source links recorded in the runbook or implementation notes.

### Task 1.3: Define Staging Environment Matrix

- **Location**:
  - `.envrc.example`
  - `docs/deployment/staging-runbook.md`
- **Description**: Document every required and optional staging environment variable with safe examples.
- **Dependencies**: None.
- **Acceptance Criteria**:
  - Required vars include `DATABASE_URL`, `SECRET_KEY_BASE`, `TOKEN_DIGEST_SECRET`, `PHX_HOST`, `PHX_SERVER`, `PORT`, and `POOL_SIZE`.
  - Optional vars include `OPENROUTER_API_KEY`, RAG embedding settings, e-commerce runtime token env vars, and `DNS_CLUSTER_QUERY`.
  - Staging explicitly documents fake LLM mode as the default.
  - Staging explicitly documents local embeddings as enabled unless VPS resource checks show this is unsafe.
  - The doc explains which vars are build-time versus runtime if relevant.
  - No real secret values are committed.
- **Validation**:
  - Documentation review against `config/runtime.exs` and `config/prod.exs`.

## Sprint 2: Phoenix Release And Container Packaging

**Goal**: Package the app as a repeatable release image suitable for staging.

**Demo/Validation**:

- A local container image can build.
- The image can boot with staging-like env vars.
- `/up` responds through the release server.

### Task 2.1: Add Docker Release Packaging

- **Location**:
  - `Dockerfile`
  - `.dockerignore`
  - optional `rel/overlays/bin/server` if generated/needed
- **Description**: Add release-oriented Docker packaging for Phoenix 1.8 with assets compiled during build and runtime env loaded at container start.
- **Dependencies**: Sprint 1 deployment choice.
- **Acceptance Criteria**:
  - Uses the current Elixir/OTP version required by `mix.exs`.
  - Runs `mix deps.get`, compile, `mix assets.deploy`, and release build in the image build.
  - Does not bake runtime secrets into the image.
  - Includes only necessary runtime files in the final image.
- **Validation**:
  - `docker build`
  - release boot smoke with placeholder staging env.

### Task 2.2: Add Release Health And Startup Notes

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - optional release script/config files if required
- **Description**: Document how the release starts, what health endpoint the proxy should use, and how to run remote commands.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - `/up` is the primary HTTP health check unless a better app-specific endpoint is added.
  - Release eval examples are documented for migrations and operator creation.
  - Logs are checked for boot errors without exposing secrets.
- **Validation**:
  - Local release command smoke.

### Task 2.3: Validate Production Runtime Config

- **Location**:
  - `config/runtime.exs`
  - `config/prod.exs`
  - tests only if config behavior changes
- **Description**: Review production config for reverse proxy headers, HTTPS forcing, static asset manifest, port binding, database pool size, and IPv4/IPv6 behavior.
- **Dependencies**: Task 2.1.
- **Acceptance Criteria**:
  - Raw HTTP `IP:PORT` staging can serve without unwanted HTTPS redirects.
  - If a staging-only SSL toggle or compile-time environment split is needed, it is explicit and does not weaken future production defaults.
  - Health checks are not broken by forced SSL, proxy headers, or raw-port routing.
  - Static assets and widget assets are served from the release.
  - Runtime config does not expose secrets.
- **Validation**:
  - Local/proxy smoke where practical.
  - Browser QA after deploy.

## Sprint 3: Repeatable Staging Deployment

**Goal**: Deploy the release to staging using Kamal or the confirmed equivalent.

**Demo/Validation**:

- `chatbot_hub_ve` is reachable on the staging host.
- Deploy and rollback steps are documented and repeatable.
- Migrations and Oban run safely.

### Task 3.1: Add Kamal Or Equivalent Deploy Config

- **Location**:
  - `config/deploy.staging.yml` or equivalent deploy file
  - `.kamal/secrets.staging.example` or docs-only secret template
  - `docs/deployment/staging-runbook.md`
- **Description**: Add repeatable staging deployment config after confirming the VPS conventions.
- **Dependencies**: Sprint 1.
- **Acceptance Criteria**:
  - App/container/service name is unique on the VPS.
  - Registry image name is explicit; recommended image is `ghcr.io/loldlm1/chatbot_hub_ve`.
  - Server host and selected raw port are represented clearly for this staging target, starting with `http://82.39.186.26:34160`.
  - Secrets are referenced from environment/secret manager, not committed.
  - Proxy/TLS config is skipped or matched to the existing VPS pattern depending on the inspected topology.
  - Kamal accessory Postgres is used unless inspection shows an existing staging Postgres pattern is safer.
- **Validation**:
  - Dry-run/config validation if available.
  - First deploy logs reviewed.

### Task 3.2: Add Migration And Release Command Workflow

- **Location**:
  - `docs/deployment/staging-runbook.md`
  - optional deploy hooks if safe and idempotent
- **Description**: Define how migrations run for staging and how rollback behaves when migrations are present.
- **Dependencies**: Task 3.1.
- **Acceptance Criteria**:
  - Migration command runs once per deploy.
  - Failure mode is documented.
  - Rollback notes distinguish code rollback from irreversible migrations.
  - Database extensions required by this app are verified in staging.
- **Validation**:
  - Staging migration command succeeds.
  - `mix ecto.migrations` or release equivalent confirms expected state.

### Task 3.3: Configure Staging Database And Oban

- **Location**:
  - VPS/deploy secrets
  - `docs/deployment/staging-runbook.md`
- **Description**: Create or connect the staging database and confirm Oban can start without clashing with other apps.
- **Dependencies**: Tasks 3.1 and 3.2.
- **Acceptance Criteria**:
  - Kamal accessory Postgres is configured or a documented equivalent is selected.
  - Database user/schema/database are dedicated to this app.
  - Required extensions exist: `pgvector`, `pg_trgm`, `citext`, `pgcrypto`.
  - Oban queues start on staging.
  - Pool size is conservative for the VPS.
- **Validation**:
  - `/up` passes.
  - Admin jobs view loads.
  - Logs show no migration, extension, or Oban startup errors.

## Sprint 4: Staging Bootstrap And Tenant Setup

**Goal**: Bootstrap the hub data needed for a real staging e-commerce integration.

**Demo/Validation**:

- A staging operator can log in.
- A staging tenant exists with origin, widget token, e-commerce connection, sync state, and widget settings.

### Task 4.1: Create Initial Staging Operator

- **Location**:
  - remote release command
  - `docs/deployment/staging-runbook.md`
- **Description**: Use the existing operator creation task through the release environment.
- **Dependencies**: Sprint 3.
- **Acceptance Criteria**:
  - Operator email/role are configured intentionally.
  - Password is provided through a safe shell/secret path and not logged.
  - Re-running the task has the documented update behavior.
- **Validation**:
  - Login to `/admin/login` succeeds.
  - Logout and failed login behave safely.

### Task 4.2: Create Staging Tenant And Browser Boundary

- **Location**:
  - `/admin/tenants`
  - `/admin/tenants/:id/origins`
  - `/admin/tenants/:id/api-keys`
- **Description**: Create the tenant, add the staging e-commerce origin, and create a one-time widget token.
- **Dependencies**: Task 4.1.
- **Acceptance Criteria**:
  - Tenant public id is recorded in private setup notes.
  - Origin allowlist contains the exact staging e-commerce origin.
  - Widget token is copied only at one-time reveal and stored only as digest.
  - Wrong origin requests fail.
- **Validation**:
  - Admin UI smoke.
  - API origin rejection smoke.

### Task 4.3: Configure E-Commerce Connection And Catalog Sync

- **Location**:
  - `/admin/tenants/:id/connections`
  - `/admin/tenants/:id/sync-runs`
  - VPS secrets/runtime env
- **Description**: Configure the read-only staging e-commerce connection and run catalog sync.
- **Dependencies**: Task 4.2.
- **Acceptance Criteria**:
  - Raw integration token lives only in staging env/secrets.
  - Connection points to the staging e-commerce API.
  - Catalog sync completes or reports actionable errors.
  - No write/mutation endpoint is required.
- **Validation**:
  - Sync run visible in admin.
  - Product documents exist for the tenant.

### Task 4.4: Run RAG Indexing And Retrieval Smoke

- **Location**:
  - `/admin/tenants/:id/rag`
  - `/admin/tenants/:id/jobs`
- **Description**: Enqueue or run product chunk indexing so the widget can retrieve product context.
- **Dependencies**: Task 4.3.
- **Acceptance Criteria**:
  - Product chunks are created for synced products.
  - Embedding provider selection is explicit for staging.
  - Retrieval returns tenant-scoped product context.
  - RAG traces are safe and do not expose secrets.
- **Validation**:
  - Admin RAG status smoke.
  - Focused query/retrieval smoke if a safe command exists.

## Sprint 5: Cross-App Widget Installation

**Goal**: Install the hub-hosted widget in the staging e-commerce app and prove the browser flow works end to end.

**Demo/Validation**:

- Staging e-commerce loads the Phase 13 widget from staging hub.
- A storefront visitor can open the widget, start a session, submit a message, and receive a safe assistant response.

### Task 5.1: Install Widget Snippet In Staging E-Commerce

- **Location**:
  - external staging e-commerce app
  - `docs/ecommerce-integration-contract.md` if corrections are needed
- **Description**: Add the generated `embed.js` snippet with the staging tenant public id and widget token.
- **Confirmed Origin**: `http://82.39.186.26:34159`.
- **Dependencies**: Sprint 4.
- **Acceptance Criteria**:
  - Script loads from the staging hub host.
  - Widget config uses only browser-safe token.
  - Storefront CSP allows the iframe/script as needed for raw `IP:PORT` staging.
  - Widget iframe remains visually isolated from storefront CSS.
- **Validation**:
  - Browser smoke on desktop and mobile viewport.

### Task 5.2: Validate Widget API Flow

- **Location**:
  - staging hub
  - staging e-commerce storefront
- **Description**: Exercise the public widget APIs from the real storefront origin.
- **Dependencies**: Task 5.1.
- **Acceptance Criteria**:
  - Session start/resume succeeds from allowed origin.
  - User message submit succeeds.
  - Streaming or synchronous response path behaves as configured.
  - Public errors are safe for invalid token, invalid origin, rate limit, and provider failure.
- **Validation**:
  - Browser QA plus server log review.

### Task 5.3: Validate Retrieval And LLM Mode

- **Location**:
  - staging hub config/admin
- **Description**: Confirm whether staging is using fake provider or OpenRouter and verify product-grounded answers.
- **Dependencies**: Task 5.2.
- **Acceptance Criteria**:
  - Fake provider mode is acceptable for UI/connectivity smoke, or OpenRouter mode is explicitly enabled for real answer QA.
  - Product citations render when grounding metadata is present.
  - Prompt/context budgets are respected.
  - No raw prompts, customer messages, provider keys, or tokens appear in logs.
- **Validation**:
  - Safe prompt smoke through widget.
  - Log review.

## Sprint 6: Ephemeral Token-Efficient Browser QA

**Goal**: Add compact browser QA coverage for staging-critical paths without noisy artifacts.

**Demo/Validation**:

- A single command can run compact Chromium smoke checks against staging URLs without committing Playwright harness files.
- Failures report a short useful error and artifact path.

### Task 6.1: Bootstrap Ephemeral QA Harness

- **Location**:
  - outside the repo, for example `/tmp/chatbot_hub_ve-web-qa`
  - `docs/deployment/staging-runbook.md`
- **Description**: Use `token-efficient-web-qa` templates/scripts to generate a compact Playwright harness outside the repository when QA is run.
- **Dependencies**: Sprint 2 or local server availability.
- **Acceptance Criteria**:
  - Harness files are not committed to the project.
  - Base URL is configurable.
  - Artifacts are stored outside committed paths.
  - Authenticated smoke credentials are passed only through environment variables.
  - Output is compact enough for agent review.
- **Validation**:
  - `npm install` in the temporary harness directory.
  - `npx playwright install chromium` where needed.

### Task 6.2: Add Staging Smoke Specs

- **Location**:
  - temporary harness tests outside the repo
  - `docs/deployment/staging-runbook.md` for the command list
- **Description**: Cover the minimum staging QA flows.
- **Dependencies**: Task 6.1.
- **Acceptance Criteria**:
  - `/up` health check.
  - Admin login page renders.
  - Admin authenticated smoke can run when safe credentials are provided through env.
  - Widget loader script returns JavaScript.
  - Widget iframe renders.
  - Storefront embed smoke can target the staging e-commerce URL.
  - Invalid-origin or invalid-token check is covered where practical.
- **Validation**:
  - Compact Playwright run locally.
  - Compact Playwright run against staging after deploy.

### Task 6.3: Document QA Commands And Artifacts

- **Location**:
  - `docs/deployment/staging-runbook.md`
- **Description**: Document exactly how to run staging browser smoke checks after deployment. Local browser QA is no longer the default once staging is healthy because the local environment is too slow for routine runtime QA.
- **Dependencies**: Task 6.2.
- **Acceptance Criteria**:
  - Commands include staging base URL examples.
  - The runbook says to prefer staging browser QA after deployment is healthy.
  - Local browser QA is reserved for focused debugging or cases where staging cannot reproduce the issue.
  - Required env vars for authenticated smoke are listed without values.
  - Output expectations match `token-efficient-web-qa` compact rules.
  - Artifact paths are named but not pasted into docs as long logs.
  - The runbook says the harness is intentionally generated outside the repo.
- **Validation**:
  - Run command once and summarize pass/fail counts.

## Sprint 7: Runbook, Rollback, And Security Review

**Goal**: Leave staging operable by a human or future agent without rediscovering the deployment.

**Demo/Validation**:

- A deploy, rollback, smoke test, and troubleshooting loop can be followed from docs.
- Security-sensitive boundaries are reviewed after real deployment.

### Task 7.1: Write Staging Runbook

- **Location**:
  - `docs/deployment/staging-runbook.md`
- **Description**: Create the canonical staging deployment and QA guide.
- **Dependencies**: Sprints 1-6.
- **Acceptance Criteria**:
  - Includes deploy, migrate, rollback, logs, health, operator bootstrap, tenant setup, widget install, catalog sync, RAG indexing, QA, and troubleshooting.
  - Uses placeholders for secrets and private infrastructure values.
  - Explains where real secrets live.
- **Validation**:
  - Dry read-through by following the command sequence with placeholders.

### Task 7.2: Security And Privacy Review

- **Location**:
  - `docs/security.md` if updates are required
  - implementation tests if gaps are found
- **Description**: Review staging behavior for token secrecy, origin validation, log safety, admin access, and tenant isolation.
- **Dependencies**: Sprints 4-6.
- **Acceptance Criteria**:
  - Browser payloads contain no admin/integration/OpenRouter secrets.
  - Logs do not contain raw customer messages, prompts, provider payloads, or tokens.
  - Widget token is the only browser credential.
  - Tenant origin allowlist is exact.
  - Admin pages remain authenticated and role-aware.
- **Validation**:
  - Manual browser/network review.
  - Focused tests if defects are found.

### Task 7.3: Final Verification And Handoff

- **Location**:
  - repo root
  - staging host
- **Description**: Run final local checks and staging smoke checks, then record results.
- **Dependencies**: All prior sprints.
- **Acceptance Criteria**:
  - `mix precommit` passes locally unless an environment blocker is documented.
  - Docker/release build passes.
  - Staging deploy succeeds.
  - Staging QA smoke passes or has documented known failures.
  - Diff is reviewed for secrets before commit.
- **Validation**:
  - `mix precommit`
  - Docker build command selected in Sprint 2
  - token-efficient browser QA command selected in Sprint 6

## Test And Verification Strategy

- **Local Elixir**: `mix precommit` for code changes when practical; documentation-only changes may skip it.
- **Focused tests**: Add or run specific tests only if deployment config changes app code, runtime behavior, or security-sensitive paths.
- **Assets**: `mix assets.deploy` through Docker/release build.
- **Container**: local `docker build` and release boot smoke only when deployment packaging changes or staging deploy cannot isolate the issue.
- **Database**: staging migrations plus extension verification.
- **Admin**: login page, authenticated dashboard, tenant detail, jobs, sync, and RAG pages.
- **Widget**: loader script, iframe render, session start, message submit, response state, citation chips, mobile viewport, and raw `IP:PORT` origin handling against staging by default.
- **Security**: origin rejection, invalid widget token rejection, no secret leakage in browser payloads/logs.
- **Output discipline**: Use `token-efficient-web-qa` compact output; report pass/fail counts, failed test names, first useful error line, and artifact paths only.

## Deployment Risk Notes

- The VPS already hosts other staging apps, so proxy, port, network, and container names must be inspected before writing final deploy config.
- `force_ssl` is enabled in production config; raw HTTP `IP:PORT` staging needs an explicit staging-safe config path or it may redirect to HTTPS and break QA.
- `PHX_HOST` must match the staging host/IP behavior or generated URLs/widget assets can be wrong.
- Staging Postgres must support `pgvector`, `pg_trgm`, `citext`, and `pgcrypto`.
- Brand-new staging databases can make the first web boot restart until migrations create Oban tables. Run migrations promptly during first setup and then let Kamal health checks recover or retry the deploy.
- Direct port publishing means one-off `kamal app exec` containers also try to bind `34160:4000`. Use `--reuse` only for release commands that do not start the Phoenix endpoint, or use a manual `docker run` without `--publish`.
- Bumblebee/EXLA local embeddings can consume meaningful CPU/RAM on a small VPS. Staging should enable embeddings, but with conservative worker/concurrency settings after resource inspection.
- OpenRouter real-provider QA can spend money. Fake provider mode is the default for deployment smoke; real provider mode should be a deliberate later smoke with constrained prompts.
- Widget origin validation requires exact e-commerce staging origin. Mixed `http`/`https`, port, or subdomain differences will fail by design.
- Raw widget tokens are one-time reveal values; losing one requires rotation.
- Ephemeral browser QA keeps the repo clean, but the runbook must be clear enough that future agents can regenerate the harness quickly.

## Rollback Strategy

- Prefer code/image rollback through Kamal or the chosen deploy tool.
- Keep database migrations forward-compatible whenever possible.
- If a migration is not safely reversible, document the manual rollback boundary before deployment.
- Keep the previous working image/tag available until staging smoke passes.
- If widget installation breaks the staging e-commerce page, remove or disable the snippet first, then debug hub-side behavior.
- If OpenRouter causes instability or cost concerns, switch staging back to fake provider or a cheaper configured model before continuing QA.

## Confirmed Answers

1. Initial staging should use raw `IP:PORT` on `82.39.186.26`; no domain/TLS requirement for the first pass.
2. Prefer `admin@82.39.186.26` for safer deploy operations if permissions allow it; use `root@82.39.186.26` only for setup requiring elevated access.
3. Prefer Kamal first, after inspecting the existing VPS deployment shape.
4. Prefer Kamal accessory Postgres for staging so the database lifecycle is explicit and easier to move later.
5. Use fake LLM provider mode by default for first staging QA.
6. Enable embeddings on staging because retrieval quality is part of the QA target.
7. The staging e-commerce origin is `http://82.39.186.26:34159`.
8. Do not commit a Playwright harness. Generate it outside the repo with `token-efficient-web-qa` when needed, and document the exact commands in the staging runbook.
9. Use GHCR to match the existing Spree staging deployment. Recommended image namespace: `ghcr.io/loldlm1/chatbot_hub_ve`.
10. Use `34160` as the preferred first raw HTTP port for `chatbot_hub_ve` staging.
11. Use `admin@82.39.186.26` as the default deploy user; it already has Docker access.
12. Use separate ignored environment files for staging and future production values. `.envrc` should source only the target environment being operated.
13. After staging is confirmed healthy, prefer staging for browser/runtime QA and reserve local app runs for focused checks only.

## Resolved Implementation Inputs

1. Use `34160` as the Phase 14 staging HTTP port.
2. Keep `KAMAL_SERVICE=chatbot_hub_ve_staging`.
3. Use staging-specific env/secrets now; add production-specific env/secrets only when the production deployment phase exists.
