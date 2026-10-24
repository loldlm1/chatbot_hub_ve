# Commerce, search and security contract

## Authority and versions

The integration is read-only. Rails owns catalog/stock/price/policies and native
commerce. Phoenix owns derived catalog/search/chat; Next owns presentation.
Current custom contract: `2026-05-07`, namespace
`/agentic-assistant-platform/v1`. Spree 6 Store API v3 / SDK 2 rc4 is a separate
Next commerce interface; do not rename the custom v1 namespace to v3.

No cart, checkout, order, product mutation, reservation, payment quote or support
handoff is authorized by this contract. Those need a new version/security plan.

## Credentials and scope

| Credential | Boundary |
| --- | --- |
| Rails custom bearer | Phoenix server → scoped Rails custom API |
| Rails publishable key | Next server → native Store API; server-only in this application |
| Phoenix integration key, `integration:catalog:read` | Next server → storefront search |
| Phoenix integration key, `integration:catalog:events` | Rails sender → derived-catalog callbacks |
| Widget key | Browser chat only, low privilege plus tenant/origin validation |
| Admin/session/provider credentials | Internal owner/server boundaries only |

Infer tenant from token digest, not `tenant_id` in params. Active owner/tenant,
key type/scopes, connection and store selection all remain required. A token for
one store cannot authorize another host/store. Organization tokens/knowledge
scopes and provider credentials remain separately authorized.

Generated API/widget/integration/admin keys use HMAC-SHA256 digests and one-time
raw-key disclosure. Login session tokens use plain SHA-256 hashes and private
session cookies; they do not depend on the API-key pepper. Stable
`TOKEN_DIGEST_SECRET` is that HMAC pepper, not an API token. Encrypt outbound
commerce/provider credentials using the Vault key; prefer encrypted connection
credentials over legacy runtime env references. Server-only credentials must not
reach browser assigns/templates/JS/storage; no raw keys or session tokens belong
in logs, telemetry, errors, exports or external research tools. Only the scoped
low-privilege widget key and private session cookie cross their normal browser
boundary. Authenticated owners may receive generated integration/admin keys only
in immediate creation/rotation handoff, never persisted, flashed, put in URLs or
sessions, logged/audited or redisplayed after remount/navigation.

New agent provider connections are owned by exactly one tenant or organization;
organization knowledge membership cannot select another tenant's credentials.
Every owner mutation rechecks the persisted active owner/session and active scope.
OAuth state is single-use, expiring and bound to that initiating session. The
HTTP127.0.0.1 callback carries only the official authorization exchange, never
assistant content. JWT signature/issuer/audience/nonce and granted inference
scopes are verified before encrypted storage. Expired or ambiguous rotating
refreshes require reauthorization; late completion cannot restore a replaced
connection. Owner-requested renewal is a one-shot durable job bound to the current
session, scope, connection and credential version at claim and adoption. Network
work holds no application transaction. Successful rotation keeps current choices,
clears old proofs and requires explicit profile verification. Registration/model
discovery never sets a completed-inference proof.

The Vault uses OTP AES256GCM with fresh IVs and authenticated failure handling,
preserving the previous GCM envelope/key configuration. Real credentials require
a private key, not the public development fixture key. ReqLLM debug/payload
exports are disabled and its application logs are suppressed because upstream
non-debug failures include raw provider bodies/headers. The project emits bounded
errors. Hidden reasoning is excluded from its stream projection.

## Rails producer

```http
GET /agentic-assistant-platform/v1/health
GET /agentic-assistant-platform/v1/profile
GET /agentic-assistant-platform/v1/catalog/products?cursor=...&updated_after=...
GET /agentic-assistant-platform/v1/catalog/products/:id
GET /agentic-assistant-platform/v1/policies
POST /agentic-assistant-platform/v1/live-facts
Authorization: Bearer <server-only custom credential>
```

Profile fields: `contract_version`, `store_id`, `name`, `url`, `locale`, `currency`,
`metadata`. Catalog pages carry `contract_version`, `products`, nested
`pagination` (`next_cursor`, `previous_cursor`, `has_more`, `page_size`,
`total_count`). `total_count` may be absent/null for other producers; Rails uses
50-item pages. Cursors are opaque; preserve `updated_after` semantics.

Canonical product fields:

```text
external_id variant_ids locale slug name description sku categories tags options
status purchasable in_stock currency price_min price_max popularity_score
updated_at checksum url image_urls metadata
reference_currency reference_price_min reference_price_max exchange_rate
exchange_rate_updated_at price_updated_at
```

The last six reference fields are optional. Current Rails custom IDs are stable
`spree_product_<integer>` strings; treat them as opaque. Detail lookup/feed/live
facts preserve that identity. Native Store v3 product and variant IDs are a
separate namespace; never derive a variant from a custom product ID.

Use exact decimal strings/Decimal for money/rates, not binary floats. Missing
or null optional facts are unknown, not zero. Preserve explicit false, zero and
non-purchasable facts. Local currency price is authoritative; reference prices
are informational. `exchange_rate` means local-currency units per one reference
unit. Catalog uses `reference_price_min/max`; live facts use `reference_price`.
Retain rate/price timestamps and provenance. Checksum changes include changed
reference fields; do not invent a rate from stale/missing data.

`live-facts` is POST solely for structured product-ID/SKU query input. Bound
requests to five retrieved products and group by owner/connection; credentials
stay server-side. Near-answer enrichment prefers current facts, including false
and zero, with catalog fallback only for missing/nil values. The storefront
search endpoint below intentionally does not perform this enrichment.

Canonical examples remain in [priv/examples/ecommerce_contract](../priv/examples/ecommerce_contract/).
The producer-derived Spree 6 fixture is
[test/support/fixtures/ecommerce/spree6_contract.json](../test/support/fixtures/ecommerce/spree6_contract.json).
Fixtures establish contracts; live loopback acceptance is separately recorded.

## Sync and derived deletion

Scope every document by tenant, connection and external ID. Persist provider
version/checksum/update time and sync-run outcome. Preserve active/draft source
status; unavailable/draft/deleted documents cannot masquerade as purchasable
search results. Rebuild corresponding chunks when relevant source content changes.

Only a successfully completed full feed may soft-delete missing documents for
that connection/tenant. Failure on any later page or an incremental/partial run
must not delete unseen products. Soft deletion removes search eligibility and
marks associated chunks deleted/skipped; another connection/tenant is unchanged.

## Rails → Phoenix callbacks

```http
POST /api/v1/integrations/catalog/sync-request
POST /api/v1/integrations/catalog/product-updated
POST /api/v1/integrations/catalog/product-deleted
Authorization: Bearer <catalog-events integration key>
X-Idempotency-Key: <source-event-uuid>
X-Agentic-Assistant-Platform-Timestamp: <current UTC ISO-8601 timestamp>
Content-Type: application/json
```

Body fields: `event_type` (`catalog.sync_request`, `catalog.product_updated` or
`catalog.product_deleted`), `source: "spree_store_ve"`, exact `source_store_id`,
`occurred_at`, bounded safe `metadata`; focused events include `external_id`, and
updated may include `sku`. No raw credentials/customer/cart/order/full product dump.
Header freshness has five-minute allowed skew; body `occurred_at` records source
time. Token-derived tenant plus source/store maps to exactly one active connection.

Callbacks store an event and enqueue Oban work, then return `202` with `event`
(`id`, `event_type`, `status`, `duplicate`, `received_at`). Idempotency keys are
unique per tenant; duplicates return `202`, `duplicate: true`, without another
job. Product-updated signals trigger authenticated source detail refetch, not
payload-driven writes. Deleted products soft-delete derived documents/chunks;
missing documents are idempotent ignored events. Sync-request queues a full sync.
`/api/v1/integrations/policies/updated` remains reserved, not implemented.

Preserve public errors such as `unauthorized`, `insufficient_scope` and existing
validation/connection/replay codes. Actual router/controllers/tests own the full
error vocabulary; do not replace denied scope with success or silently widen it.

## Next server → Phoenix search

```http
POST /api/v1/storefront/search
Authorization: Bearer <catalog-read integration key>
Content-Type: application/json

{"query":"linterna","limit":5}
```

`q`/`top_k` aliases are supported. Trim query, require at least two alphanumeric
characters, maximum 200 characters; positive limit defaults/clamps to five.
Response: `search` (`query`, `limit`, `result_count`, `retrieval_mode`) and
`results`. Retrieval is chunks/keyword with `use_embeddings: false`; no LLM,
synchronous live-facts, embedding-provider or catalog sync call occurs here.
Before indexing, product searchable text is the fallback.

Public result projection: `title`, `url`, `image_url`, `description_excerpt`,
`external_id`, `sku`, `facts_source`, `currency`, `price`, `price_ves`, `price_usd`,
`reference_currency`, `reference_price`, `exchange_rate`, rate/price timestamps,
`in_stock`, `available`, `purchasable`, `retrieval_mode`. Internal IDs, citation
keys, scores, prompts, tokens and debug/provider payloads stay private.
Public product URLs target Next; media URLs target Rails. Set connection
`metadata.public_storefront_base_url` explicitly; allow only HTTP(S) media URLs.

Next config is server-only `PHOENIX_STOREFRONT_SEARCH_URL` and
`PHOENIX_STOREFRONT_SEARCH_TOKEN`, existing
`PHOENIX_STOREFRONT_SEARCH_TIMEOUT_MS` default 2,500 ms. Plain guest first-page
queries use Phoenix. Authenticated, filtered, sorted and later-page queries use
native Rails. Successful zero stays zero; disabled/degraded/timeout responses
fall back to Rails. Do not raise timeouts to hide a failed dependency.

Phoenix cards are incomplete navigation projections: `variant_count: 0`,
`default_variant_id: ""` because the installed SDK requires a string. Existing
card guards show detail/options links, never quick-add. Preserve title/price/
image/slug/availability; resolve native variants on detail, with no hydration or
ID translation. Native SDK cards retain their quick-add/options behavior.

## Widget and platform security

Preserve `/widget/v1/embed.js`, `/widget/v1/frame`, output bundle filenames,
script data attributes, `window.AgenticAssistantPlatformVeWidget`, postMessage
names, storage keys, DOM/CSS hooks, API payloads, SSE events and public errors.
Widget browser requests use tenant public ID, widget token, request Origin and
scoped anonymous session identity. The iframe carries the effective storefront
parent origin in `X-Widget-Parent-Origin`, derived from the validated postMessage
event origin. Raw widget tokens travel through validated postMessage, never
iframe URLs. Organization widget scope remains explicit.
Validate postMessage origins and payload shape; parent page context affects
layout/context only. Clean up listeners, timers, observers, abort controllers,
pending network work and globals on teardown. No new widget runtime is implied.

Internal admin is active-owner-only. Native summary views show bounded safe IDs,
statuses, counters and nullable usage/cost with coverage. Scoped conversation and
turn details link to the scoped run monitor. Its message/tool content loads only
on explicit expansion after current authorization.
Lease capabilities, credentials, raw prompts/provider bodies and private reasoning
are excluded. Builder, prompt reconstruction, old attempt inspectors and exports
are retired. Return paths remain restricted to the current tenant's admin routes.
Admin analytics allow at most 31 inclusive UTC days; unknown costs cannot become
zero or an unlabeled hypothetical estimate. Merchant trace access requires the
current native Spree permission and exact immutable tenant/store/issuer boundary; owner role alone grants no commerce
mutation authority.

The replacement runtime has a separate owner-controlled OpenRouter entitlement,
disabled by default. Each tenant receives USD 10 per UTC calendar month when
enabled, with no rollover or refill on toggle or credential rotation. Storefront,
admin, memory and child dispatches share the same allowance. Organization-owned
runs cannot draw tenant funds. OpenAI has operational limits but no application
USD allowance; authentication or eligibility errors never trigger paid fallback.

Before an actual OpenRouter send, PostgreSQL reserves integer USD micros against
a qualified maximum charge. Each actual retry has its own reservation. Missing
pricing denies dispatch; missing cost or generation identity retains a liability.
Known charges settle the original month's bucket, including explicit zero. Older
unresolved holds reduce current availability. Conflicting costs or generation IDs
retain a conservative hold; a charge above its qualified bound stops further
fallback admission. Feature changes, restarts and renewal cannot erase liabilities.
Reconciliation uses the originating credential and fixed HTTPS generation lookup,
outside database transactions. It never resends inference or invents zero cost.
Accounting JSON retains exact decimal values. SDK floating-point cost projections
leave the reservation held until that lossless lookup supplies evidence.
Financial truth commits independently of retryable content-free usage projection.
The legacy check-before-send budget and provider stack are removed.

Widget abuse counters are shared in PostgreSQL behind a cheap local gate. Defaults
are 10 starts per minute per IP/origin; message submissions are 10 per session,
30 per IP/origin and 120 per tenant per minute. Stream connections retain their
separate 30-per-minute ceiling. The socket peer supplies the client IP unless a
server-configured trusted proxy chain is validated. Caller headers cannot choose
trusted proxies, tenant ownership or session counter identities.

## Private native admin assistant

This boundary is separate from read-only custom commerce v1. Native Rails Admin
API/MCP owns commerce authorization and mutation truth. Phoenix integration
bindings are configured by platform owners with fixed HTTPS origins, a pinned
public RSA key, native store/public-client IDs and an encrypted integration token.
The UUID tenant binding maps to the existing Phoenix tenant; caller tenant IDs
never select ownership. Public fixture encryption keys cannot accept real grants.

`POST /api/admin-assistant/session` redeems a signed Rails bootstrap once and
returns only an ephemeral assistant capability plus the native PKCE consent URL.
`GET /admin-assistant/oauth/callback` consumes expiring state/code server-side and
returns credential-free text. The capability authenticates private conversation,
turn, run, exact approval and receipt-reconciliation APIs. Bodies use HTTPS, exact
assistant origin and no-store responses. `POST /api/admin-assistant/session/renew`
requires both the old capability identity and a fresh same-actor Rails assertion;
expiry alone cannot authorize reading or inference. `DELETE` revokes the session.
Spree tokens, PKCE verifier, integration/provider keys never enter browser storage,
frame URLs, assigns, transcripts or logs. Native consent remains limited to staff
who can already manage OAuth applications; no shared owner grant is introduced.

`GET /admin-assistant/frame/:integration_id` is a credential-free document with
`frame-ancestors` restricted to its configured Rails HTTPS issuer. The parent sends
only a one-use signed bootstrap assertion/nonce through exact origin/source and
instance checks. A native host can request `consent_via_parent: true`; the frame
then sends `aapv-admin:consent-required` with the verified Rails authorization URL
to that exact parent and hides its direct consent link. The host must finish the
native popup session refresh before issuing bootstrap, then navigate within the
already-mounted native consent SPA. This preserves refresh-token revocation;
popup messages carry no human JWT, bootstrap assertion or assistant capability.
The frame uses same-origin authenticated fetch with credentials
omitted; it stores no capability in cookies, URLs or browser storage. Renewal,
authorization loss and teardown abort pending reads and clear protected content.
`GET /api/admin-assistant/traces`, `/:id` and `/:id/content/:event_id` expose bounded
first-party projections only under current native trace permission; expansion is
explicit. The native Rails dashboard mounts this frame under current per-staff
consent and store authority; Flutter remains deferred.

Qualified native MCP writes require exact expiring human approval and atomic Rails
preconditions. The durable local effect ledger retains unresolved outcomes through
cancellation, revocation and restarts. Only current native operation authority and
a terminal receipt can reconcile; client/model assertions cannot release a hold.
See [execution](workflows.md#native-spree-admin-execution) and
[recovery](operations.md#admin-unknown-effect-recovery).

## Retention

| Data | Default retention |
| --- | --- |
| Redacted message/tool bodies, raw memory copies, checkpoints and trace scratch | At most 30 days; earliest source expiry wins |
| Idle chat-session expiry | 30 days |
| Usage events, integration events | 90 days |

Reads deny expired bodies immediately; scheduled bounded workers remove content.
Message/turn/run identities remain to preserve financial and action references.
Approval payloads/nonces and child scratch bodies are cleared without deleting
unknown-effect holds or native operation receipts. Cleanup is idempotent and also
covers disabled owners. An old checkpoint cannot renew or recreate expired data.
Raw events, summaries, reasoning-attempt products and context manifests inherit
source deadlines; accepted safe observations/conclusions/cards retain their own
policies, including explicitly durable memory without `expires_at`. Content-free
usage, financial liabilities and action audit retain separate policies. Legacy
attempt/snapshot audit tables and their pruners are retired. No permanent full
transcripts by default. Never log raw messages, prompts, credentials, provider/tool
payloads or full request/response bodies.
See [operations](operations.md#debugging) for redacted correlation/recovery.
