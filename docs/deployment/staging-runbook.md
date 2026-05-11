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

## Files

- `Dockerfile`: Phoenix release image with Tailwind/npm asset build.
- `config/deploy.yml`: Kamal app, registry, direct-port staging, env, and Postgres accessory config.
- `config/deploy.staging.yml`: destination marker for `kamal ... -d staging`.
- `.kamal/secrets.staging.example`: copy to `.kamal/secrets.staging`.
- `.envrc.example`: safe local variable examples.

## Local Environment

Load the local deployment variables through `direnv`:

```bash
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

## Migrations

Run migrations after the first successful deploy:

```bash
kamal app exec -d staging -p "bin/migrate"
```

Check app health:

```bash
curl -fsS http://82.39.186.26:34160/up
```

## Operator Bootstrap

Create or update the first internal operator through the release:

```bash
kamal app exec -d staging -p \
  -e ADMIN_EMAIL:$ADMIN_EMAIL \
  -e ADMIN_PASSWORD:$ADMIN_PASSWORD \
  -e ADMIN_ROLE:${ADMIN_ROLE:-owner} \
  "bin/chatbot_hub_ve eval 'ChatbotHubVe.Release.create_operator_from_env()'"
```

Before running this, provide `ADMIN_EMAIL`, `ADMIN_PASSWORD`, and `ADMIN_ROLE`
through a safe shell environment. Do not persist the admin password in Kamal app
secrets; pass it only for this one release eval command.

## Tenant And Integration Setup

In `/admin`:

1. Create a tenant for the staging e-commerce app.
2. Add exact origin `http://82.39.186.26:34159`.
3. Create a widget token and copy the raw value only once.
4. Configure the e-commerce connection to the staging store API.
5. Keep the raw e-commerce token in `SPREE_STORE_TOKEN` or a similarly named runtime env var.
6. Run catalog sync.
7. Run RAG product chunk indexing.
8. Install the generated widget snippet into the staging e-commerce app.

## Browser QA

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
