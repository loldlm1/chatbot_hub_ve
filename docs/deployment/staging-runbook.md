# Staging Deployment Runbook

This runbook deploys `chatbot_hub_ve` to the current staging VPS with Kamal and
validates the staging e-commerce to chatbot hub path.

The first staging deployment intentionally uses raw HTTP `IP:PORT`:

- E-commerce staging origin: `http://82.39.186.26:34159`
- Chatbot Hub staging target: `http://82.39.186.26:34160`
- Deploy user: `admin@82.39.186.26`
- Image: `ghcr.io/loldlm1/chatbot_hub_ve`

This is a staging-only setup. A future domain/TLS deployment should re-enable
Phoenix force SSL at build time and use Kamal proxy routing instead of direct
port publishing.

Current status:

- Staging hub is deployed and healthy at `http://82.39.186.26:34160`.
- `/up` returns `{"status":"ok","app":"chatbot_hub_ve"}`.
- `/admin` redirects to `/admin/login`.
- Database migrations are up.
- Initial owner operator bootstrap has been run with the configured staging env.
- Cross-app storefront/widget QA is still pending.

## Files

- `Dockerfile`: Phoenix release image with Tailwind/npm asset build.
- `config/deploy.yml`: Kamal app, registry, direct-port staging, env, and Postgres accessory config.
- `config/deploy.staging.yml`: destination marker for `kamal ... -d staging`.
- `.kamal/secrets.staging.example`: copy to `.kamal/secrets.staging`.
- `.envrc.example`: minimal `direnv` loader example.
- `.env.staging.example`: staging deployment environment example.
- `.env.production.example`: future production environment example.

## Local Environment

Load the local deployment variables through `direnv`:

```bash
direnv allow
```

Keep target environments separate. The recommended pattern is:

- Keep `.envrc` untracked as the active loader.
- Keep staging values in an ignored `.env.staging`.
- Keep future production values in an ignored `.env.production`.
- Source exactly one target from `.envrc`:

```bash
source_env .env.staging
```

Do not load staging and production values in the same shell. Production must use
its own `SECRET_KEY_BASE`, `TOKEN_DIGEST_SECRET`, database credentials, provider
keys, e-commerce credentials, host, scheme, and deploy service identity. The
current Phase 14 deployment is staging-only; production should get its own
Kamal destination/config and `.kamal/secrets.production` file later.

To initialize from examples:

```bash
cp .envrc.example .envrc
cp .env.staging.example .env.staging
direnv allow
```

Verify variable presence without printing secrets:

```bash
for v in \
  KAMAL_SERVICE \
  KAMAL_IMAGE \
  KAMAL_REGISTRY_SERVER \
  KAMAL_REGISTRY_USERNAME \
  KAMAL_REGISTRY_PASSWORD \
  KAMAL_HOST \
  KAMAL_SSH_USER \
  KAMAL_SSH_PORT \
  KAMAL_HTTP_PORT \
  SECRET_KEY_BASE \
  TOKEN_DIGEST_SECRET \
  CHATBOT_HUB_DATABASE_PASSWORD
do
  if [ -n "${!v:-}" ]; then echo "$v=set"; else echo "$v=missing"; fi
done
```

Expected non-secret staging values:

```bash
export KAMAL_SERVICE=chatbot_hub_ve_staging
export KAMAL_IMAGE=loldlm1/chatbot_hub_ve
export KAMAL_REGISTRY_SERVER=ghcr.io
export KAMAL_HOST=82.39.186.26
export KAMAL_SSH_USER=admin
export KAMAL_SSH_PORT=22
export KAMAL_HTTP_PORT=34160
```

Generate missing staging secrets locally and store them only in `.envrc` or a
secret manager:

```bash
mix phx.gen.secret
openssl rand -base64 32
```

Use the first value as `SECRET_KEY_BASE` and the second value as
`CHATBOT_HUB_DATABASE_PASSWORD`. Keep the existing `TOKEN_DIGEST_SECRET` stable
because token digests depend on it.

## Kamal Secrets

Copy the example file:

```bash
cp .kamal/secrets.staging.example .kamal/secrets.staging
```

Do not commit `.kamal/secrets.staging`.

The file references local environment variables. It should not contain raw
literal secrets unless you intentionally keep it untracked and private.

For production later, use a separate ignored file:

```bash
.kamal/secrets.production
```

Do not reuse `.kamal/secrets.staging` for production.

## Preflight

Confirm local tooling:

```bash
kamal version
docker version
ssh admin@82.39.186.26 'id && docker ps --format "{{.Names}}\t{{.Ports}}"'
```

Confirm the target port is still free:

```bash
ssh admin@82.39.186.26 'ss -H -tuln | awk "{print \$5}" | grep -E ":(34160)$" || true'
```

The command should print nothing. If it prints a listener, choose another high
port and update `KAMAL_HTTP_PORT`.

## Build And Local Smoke

Build the staging image locally with SSL redirects disabled:

```bash
docker build --build-arg PHX_FORCE_SSL=false -t chatbot_hub_ve:staging-local .
```

The Dockerfile sets `XDG_CACHE_HOME=/app/.cache` so Bumblebee/EXLA can cache
model artifacts in a writable directory at runtime.

## Container Resource Plan

The current VPS staging host is shared with the Spree staging stack:

- CPU: 3 vCPU.
- Memory: 7.7 GiB total with swap enabled.
- Disk: 49 GiB root volume, currently tight and should be monitored before image-heavy deploys.

Phase 14 does not set hard Docker CPU or memory limits. The app and Postgres
containers share host resources with the existing Spree containers. The
conservative staging runtime controls are:

- `chatbot_hub_ve_staging` web container: one Phoenix node, `POOL_SIZE=5`,
  fake LLM by default, local embeddings enabled for QA.
- `chatbot-hub-ve-staging-postgres`: one `pgvector/pgvector:pg16` accessory
  container with a dedicated Docker volume.
- Existing Spree staging containers remain on the same VPS and are not modified
  by this deployment.

Expected staging resource budget:

- Hub web/release: target under 1.5-2.5 GiB RAM during normal smoke QA, with
  short spikes possible on first Bumblebee/EXLA model load.
- Hub Postgres accessory: target under 512 MiB-1 GiB for staging catalog/RAG QA.
- Host reserve: leave capacity for Spree, Docker, SSH, OS services, and swap.

Production should not blindly reuse this shared raw-port staging budget. The
production phase should choose either a dedicated VPS or explicit Docker
resource limits after expected traffic, OpenRouter mode, Oban queue volume,
embedding strategy, and database placement are known.

## First Deploy

Boot the Postgres accessory and deploy the app:

```bash
kamal setup -d staging
```

If setup fails after the accessory is already created, retry with:

```bash
kamal accessory boot postgres -d staging
kamal deploy -d staging
```

This staging config disables Kamal proxy and publishes the app container
directly as `34160:4000`. That avoids changing the existing Spree proxy on
`34159`, but future redeploys may have short downtime because Docker cannot
bind the same host port for two app containers at once.

On a brand-new database, the first web boot may restart until migrations create
the Oban tables. If that happens during `kamal setup`, run the migration command
from another shell, then let `kamal setup` continue or retry `kamal deploy`.

## Migrations

Run migrations after the first successful deploy:

```bash
kamal app exec -d staging -p --reuse "bin/migrate"
```

This staging config publishes the app directly on `34160:4000`, so one-off
`kamal app exec` containers would try to bind the same port and fail. Use
`--reuse` for release commands that can safely run inside the active web
container.

Check app health:

```bash
curl -fsS http://82.39.186.26:34160/up
```

## Operator Bootstrap

Create or update the first internal operator through a one-off container that
does not publish the app port:

```bash
tmp_env="$(mktemp)"
chmod 600 "$tmp_env"
printf 'ADMIN_EMAIL=%s\n' "$ADMIN_EMAIL" >> "$tmp_env"
printf 'ADMIN_PASSWORD=%s\n' "$ADMIN_PASSWORD" >> "$tmp_env"
printf 'ADMIN_ROLE=%s\n' "${ADMIN_ROLE:-owner}" >> "$tmp_env"

remote_tmp="$(ssh admin@82.39.186.26 'mktemp')"
scp "$tmp_env" "admin@82.39.186.26:$remote_tmp"
rm -f "$tmp_env"

ssh admin@82.39.186.26 "
  chmod 600 '$remote_tmp'
  image=\$(docker ps \
    --filter label=service=chatbot_hub_ve_staging \
    --filter label=role=web \
    --format '{{.Image}}' | head -1)
  docker run --rm \
    --network kamal \
    --env PORT=4000 \
    --env PHX_HOST=82.39.186.26 \
    --env PHX_SCHEME=http \
    --env PHX_URL_PORT=34160 \
    --env-file .kamal/apps/chatbot_hub_ve_staging-staging/env/roles/web.env \
    --env-file '$remote_tmp' \
    \"\$image\" \
    bin/chatbot_hub_ve eval 'ChatbotHubVe.Release.create_operator_from_env()'
  status=\$?
  rm -f '$remote_tmp'
  exit \$status
"
```

Before running this, provide `ADMIN_EMAIL`, `ADMIN_PASSWORD`, and `ADMIN_ROLE`
through a safe shell environment. Do not persist the admin password in Kamal app
secrets; pass it only for this one release eval command.

Do not use `kamal app exec --reuse` for this operator bootstrap until the
release helper is changed to avoid starting the full Phoenix endpoint. The
current helper starts the app, so running it inside the active web container
would conflict with port `4000`.

## Tenant And Integration Setup

In `/admin`:

1. Create a tenant for the staging e-commerce app.
2. Add exact origin `http://82.39.186.26:34159`.
3. Create a widget token and copy the raw value only once.
4. Create the read-only integration token in the source e-commerce admin.
5. Configure the e-commerce connection to the staging store API and paste the source-owned bearer token once. The hub stores it encrypted and never renders it again.
6. Set the connection source reference to the stable e-commerce store ID, for example `spree-main-ve`.
7. Create a hub integration API key scoped to `integration:catalog:events` if the e-commerce backend will send webhook callbacks.
8. Run catalog sync.
9. Run RAG product chunk indexing.
10. Install the generated widget snippet into the staging e-commerce app.

`CHATBOT_HUB_CREDENTIALS_KEY` is required for staging releases so encrypted
connection credentials can be decrypted after deploy/restart. Generate a
staging-only value with:

```bash
mix run -e 'IO.puts(32 |> :crypto.strong_rand_bytes() |> Base.encode64())'
```

Keep staging and future production values separate. `SPREE_STORE_TOKEN` remains
only as an explicit external-provider fallback for integrations that cannot yet
create source-owned tokens through their own admin.

## Webhook Smoke

After creating a hub integration API key with `integration:catalog:events`, send
a compact product signal from a safe shell. Do not paste the raw token into logs
or committed files.

```bash
export HUB_INTEGRATION_TOKEN='chv_int_one_time_revealed_token'
export IDEMPOTENCY_KEY="staging-product-updated-$(date +%s)"

curl -fsS \
  -H "Authorization: Bearer $HUB_INTEGRATION_TOKEN" \
  -H "X-Idempotency-Key: $IDEMPOTENCY_KEY" \
  -H "X-Chatbot-Hub-Timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  -H "Content-Type: application/json" \
  -d '{
    "event_type": "catalog.product_updated",
    "source": "spree_store_ve",
    "source_store_id": "spree-main-ve",
    "external_id": "prod_123",
    "occurred_at": "2026-05-11T13:00:00Z",
    "metadata": {"reason": "staging_smoke"}
  }' \
  http://82.39.186.26:34160/api/v1/integrations/catalog/product-updated
```

Repeat the same request with the same idempotency key to confirm the response
returns `"duplicate": true` and does not enqueue duplicate work.

## Browser QA

After this staging deployment is healthy, use staging as the default browser QA
target. The local environment is intentionally no longer the routine browser QA
target because full local app runs are slow on the current machine. Keep local
commands for narrow checks only: docs review, formatting, compile/test checks
for code changes, Kamal config validation, Docker build validation, or focused
debugging that cannot be isolated on staging.

Do not commit a Playwright harness for this phase. Generate it outside the repo:

```bash
bash /home/loldlm/.agents/skills/token-efficient-web-qa/scripts/qa-bootstrap.sh \
  --dir /tmp/chatbot_hub_ve-web-qa \
  --url http://82.39.186.26:34160 \
  --package-manager npm

cd /tmp/chatbot_hub_ve-web-qa
npm install
npx playwright install chromium
```

Run compact smoke checks:

```bash
bash /home/loldlm/.agents/skills/token-efficient-web-qa/scripts/qa-run.sh \
  --dir /tmp/chatbot_hub_ve-web-qa \
  --url http://82.39.186.26:34160 \
  --browsers chromium
```

For the e-commerce embed path, point the harness or a one-off spec at:

```bash
http://82.39.186.26:34159
```

Report only pass/fail counts, failed test names, first useful error line, and
artifact paths.

## Logs And Status

```bash
kamal details -d staging
kamal app logs -d staging
kamal accessory logs postgres -d staging
```

Review logs for boot failures, migration errors, Oban startup, Bumblebee model
load failures, and token/secret leakage. Logs must not contain raw customer
messages, provider prompts, provider keys, widget tokens, integration tokens,
admin tokens, or session tokens.

## Rollback

For code rollback:

```bash
kamal rollback <version> -d staging
```

If direct port publishing blocks a zero-downtime redeploy, use a short
staging-only maintenance window:

```bash
kamal app stop -d staging
kamal deploy -d staging
```

If the widget breaks the staging e-commerce page, remove the widget snippet
from the e-commerce app first, then debug the hub.

Database rollbacks must be considered separately from image rollbacks. Do not
run destructive migration rollback commands unless the target version and data
impact are understood.

## Known Staging Tradeoffs

- Raw HTTP `IP:PORT` staging disables Phoenix force SSL at image build time with `PHX_FORCE_SSL=false`.
- Direct port publishing is simpler than changing the existing Spree proxy, but redeploys can have short downtime.
- Local embeddings are enabled for QA and may make first boot slower while model artifacts download and compile.
- Fake LLM provider is the default, so this validates integration and retrieval flow before spending OpenRouter budget.
