# Commerce, search and security contract

## Authority and versions

The integration is read-only. Rails owns catalog/stock/price/policies and native
commerce. Phoenix owns derived catalog/search/chat; Next owns presentation.
Current custom contract: `2026-05-07`, namespace
`/agentic-assistant-platform/v1`. Spree 6.0.0.rc6 Store API v3 / Store SDK 2.0.0-rc.5 is a separate
Next commerce interface; do not rename the custom v1 namespace to v3.

No cart, checkout, order, product mutation, reservation, payment quote or support
handoff is authorized by this contract. Those need a new version/security plan.

## Verified rc6 headless pair (2026-10-26)

Rails `339fddc1f11d6dfa6daed480a3f0423ad2a7ba6f` and Next
`8d2c7b9cb04e137fe9a4b5ab0af86a953ecd80a0` were checked against the current
headless backend. The focused seven-file offline suite passed 45 tests. A separate
owned loopback run passed 52 checks through real Rails/Phoenix HTTP and contexts:

- Health/profile, catalog list/detail, policies and live facts retained
  `2026-05-07`, opaque IDs, exact decimal strings, null prices and explicit false/
  integer-zero stock facts. Persisted catalog prices remained exact Decimals.
- Full sync and the native sync worker completed. Native lexical chunks reached
  scoped search; valid zero results stayed empty, caller tenant parameters granted
  no scope, foreign data stayed isolated and public responses capped cards at 5.
- The real Rails catalog client delivered updated/deleted events. Accepted events
  were processed; update refetched changed title/price/checksum and refreshed a
  warmed search, duplicate delivery retained its receipt without another job, and
  deletion removed the product and chunks from warmed search. Foreign data survived.
- Invalid keys returned 401, wrong scopes 403 and an unmapped source store 422.
  Health/status remained available; retired admin/widget routes returned 404.
  No provider connection, assistant run or chat turn was created. Query embeddings
  and live inference were not invoked; no frontend or staff bubble was built.

The private recipe and recovery limits are in
[operations](operations.md#rc6-headless-compatibility-rehearsal). These are local,
synthetic checks, not live-provider, staging, production or future staff-frontend
acceptance. Rails MCP/delegation remains a separate retained server boundary;
public v2 chat credentials never substitute for a staff OAuth grant.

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
one store cannot authorize another host/store. Organizations only group tenants and grant no chat, retrieval or provider scope.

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

## Chat and platform security

The legacy `/widget/v1`, v1 widget/organization-widget and admin HTTP surfaces,
LiveView sockets and legacy browser bundles are retired. No compatibility facade
is provided. The new owner presentation uses a separate protected `/owner`
namespace and allowlisted native assets; it does not restore those interfaces.
The v2 contract below remains the public chat boundary.

The low-privilege widget key remains a scoped digest credential, separate from
server integration/provider credentials. Tenant ownership and exact origin checks
remain domain invariants. Browser/parent context cannot authorize provider use,
private tenant selection, commerce mutations or a wider retrieval scope.

Internal owner intake reloads active owner authority and explicitly selects tenant
scope before calling the same durable Chat service. Broad management APIs and
merchant authority remain deferred. Model tools cannot mutate commerce, select other
tenants/connections or grant approvals. Same-conversation summaries are untrusted
context; they cannot override fresh product facts or confer private access.

No raw prompts/transcripts/reasoning/provider/tool payloads or credentials enter
public projections, routine logs or hosted traces. Provider connection status is
closed metadata. Raw key disclosure remains limited to immediate scoped creation
or rotation handoff; no redisplay or general transcript/attempt export is provided.

### Product-owner presentation

Active global product owners use `/owner/login` → `/owner/stores` → the selected
store’s Setup and Activity. This is technical platform administration, with no
merchant membership or delegated staff principal. Each request reloads the
database session and owner; mutations reauthorize and lock the active selected
tenant before native context changes and their closed audit event commit.

Owner sessions are encrypted, HttpOnly and SameSite=Lax, with Secure required in
production. Native forms and private JSON actions require CSRF; owner bodies are
capped at 16 KiB. Browser/private error formats are separate, no-store and bounded.
Untrusted fields cannot assign status, settings, provider state, tenant scope or
arbitrary key scopes. Inactive stores expose safe summaries and deny mutations.

The browser issues only widget-chat, catalog-read and catalog-events keys, with
optional future UTC expiry. Create/rotate returns the raw key once as private JSON.
It never enters cookie/flash/storage/URL/diagnostics; its immediate DOM handoff
clears on navigation. Rotation preserves the previous key until explicit revoke.
An uncertain response requires list/revoke/reissue, with no automatic retry.

Activity selects closed audit outcomes, daily domain counters and request receipts,
checking both request and run tenant IDs. It excludes transcripts, raw metadata,
prompts, tool/provider payloads, credentials and customer-history navigation.
Financial facts retain exact Decimal strings and null versus zero; unknown
currency/quota is unavailable. Status reads do not dispatch work. Commerce/provider
credentials, OAuth import, operational recovery and owner provisioning remain
private native operations.

## Shared v2 widget and private owner preview

`/assets/widget/v2/index.js` exports a native ESM mount API. Its modules and CSS
alone allow anonymous cross-origin static reads (`Access-Control-Allow-Origin: *`,
revalidation caching); owner assets and APIs do not inherit this policy. The shared
view mounts in a ShadowRoot inside the real host document, preserving that
document’s actual Origin. Shadow DOM separates styles, not host-script authority.
Public requests omit cookies and retain the widget key/capability only in memory.
Host configuration changes require destroy/remount; placement consumes explicit
insets/dialog visibility, never page scraping or history interception.

The Next root adapter reads a closed server runtime configuration. Its public
widget key is delivered to memory through a no-argument runtime action, outside
serialized page props/static output; no privileged commerce/provider key is
included. Invalid configuration disables mounting. Native SPA navigation retains
the instance, draft and conversation; cart/image dialogs hide it and the visible
purchase rail supplies measured clearance. Remote-module failure shows a bounded
unavailable state. This does not establish broader commerce SDK compatibility.

The Spree preview route is a separate native DEV plugin, requiring its explicit
flag, actual loopback HTTP origin on port 5173, native login and existing
integration-token read/write keys plus native read/manage ability. Its in-memory
transport and labeled lifecycle scenarios are simulated; it calls no chat,
bootstrap, delegation, OAuth, MCP or provider endpoint. Native sidebar, command
palette and preview dialog hide the bubble. Route/store/user changes destroy it.
Production excludes the whole harness even with its build flag enabled. These
fixture permissions are not the future merchant authorization contract.

Opening/closing preserves a mounted conversation; closing detaches readers without
cancelling inference. Stop and Retry are explicit. Reload clears client state. A persisted browser cache navigation retains a closed, detached mount; returning Back requires an explicit reopen and never submits inference. Pending mutations are aborted and reconciled explicitly when uncertain.
Replay reconnects with the same attempt and exact decimal SSE cursor string, never
submits another turn. A lost send remains uncertain until explicit reconciliation
using its original client ID. Bounded reconnect/error recovery cannot generate a
replacement request silently. Text is rendered as text; closed product cards are
navigation only, preserving null, zero and false facts.

Private owner preview uses `/owner/stores/:tenant_public_id/preview/conversations`
and corresponding conversation/turn/events/cancel/retry suffixes. Create returns
the public conversation DTO without a capability. One encrypted HttpOnly cookie
slot holds only tenant ID, conversation ID and capability; no transcript. Each
operation reloads the DB owner session, active owner/tenant, selected binding and
native capability authorization against the explicitly registered configured
dashboard Origin. Writes additionally require exact Origin and CSRF. Caller IDs
and shopper capabilities cannot create an owner binding. Preview errors remain
closed JSON, including SSE authentication failures.

The single slot can be overwritten by another tab, including out-of-order replies.
Route/slot mismatch returns `409 preview_changed` and requires explicit recreation.
A slot replacement does not revoke an older valid encrypted cookie or change an
open stream’s initial cookie snapshot. Store navigation clears the mismatched
local slot and client mount; logout revokes the real DB owner token. Shared stream
admission, replay, 29-second graceful EOF and independent 30-second lease apply to
both adapters; every replay page rechecks the appropriate authority. Detachment
does not cancel a previously accepted durable turn.

## V2 chat HTTP contract

All calls require `Authorization: Bearer <widget-key>` with `widget:chat` scope
and an exact active configured `Origin`. Tenant identity comes from the digest
key. JSON writes use `Content-Type: application/json`; bodies are capped at 16 KiB
before parsing, including unsupported media types. Credentials and capabilities
never belong in query strings. CORS negotiation grants no authority: configured
actual origins can read auth denials, while successful calls still require the
token tenant's own origin. Credentialed-cookie CORS is not enabled.

| Method/path below `/api/v2/chat` | Body / result |
| --- | --- |
| `POST /conversations` | `{}` → `201`, `conversation` plus one-time `capability` |
| `GET /conversations/:id` | `200`, `conversation` and at most 200 recent unexpired redacted `messages` |
| `POST /conversations/:id/turns` | `{"input":"...","client_turn_id":"..."}` → `202`, `turn` |
| `GET /conversations/:id/turns/:turn_id/events` | Fetch-compatible SSE; optional `cursor` and public `attempt` |
| `POST /conversations/:id/turns/:turn_id/cancel` | `{}` → `200`, current `turn` |
| `POST /conversations/:id/turns/:turn_id/retry` | `{"retry_key":"..."}` → `202`, idempotent attempt |

After creation every call also sends `X-Conversation-Capability: <capability>`.
Only its SHA-256 digest is stored. A shared widget key, public ID or another
same-tenant conversation capability does not grant this conversation. Capabilities
are not redisplayed or recoverable. Each conversation remains bound to its original
exact origin even when the tenant allows another origin. Preflight permits the
documented auth/content/capability/cursor/debug headers and GET/POST methods;
unsupported headers or origins are denied.

`conversation` contains `id`, `status`, `expires_at`, `version`. Messages contain
`role`, `sequence`, `text`. Turns contain `id`, `status`, public `attempt`, immutable
claim `generation`, bounded `error` and the relative `events` URL. Turn status is
`queued`, `running`, `completed`, `failed` or `cancelled`. Input is nonempty
UTF-8, at most 1,500 characters/8,000 bytes. Client/retry keys are 8–160 ASCII
letters, digits, `_` or `-`. Repeated client IDs return one accepted turn/job.
Retry requires the latest eligible failed/cancelled turn and retains its original
input. Public fields cannot invoke owner/setup, provider, quota/reset, tool-authority
or private audit functions.

SSE uses `Accept: text/event-stream`. Frames have `id`, `event`, JSON `data`;
the DTO contains `id`, `type`, `turn_id`, `attempt`, `generation`, `payload`.
The closed event vocabulary is `turn.started`, `text.delta`, `tool.started`,
`tool.completed`, `turn.completed`, `turn.failed`, `turn.cancelled`. Delta payloads
contain redacted `text`; tool payloads contain allowlisted `name` and `status` only.
`tool.completed` status may be `completed` or `failed`; the event name alone is
not success. Completed payload keys are `conversation_version` and `citations`
(up to five safe cards); failed/cancelled payloads contain a bounded reason. No hidden reasoning,
tool arguments/results, provider body or credentials enter SSE.

Reconnect with `Last-Event-ID` or `cursor` (not both), preferably also the expected
public `attempt`. Start from zero; consume owned current-attempt events and
deduplicate IDs. Reconnect may repeat a received ID but never creates a new answer
or provider request. Expired history, foreign/unknown cursors and previous attempts
return stable errors instead of regeneration. Subscription precedes catch-up and
committed-row polling covers missed notifications. Heartbeat comments keep idle
streams observable. Healthy streams close gracefully within 30 seconds; an independent lease also
releases a blocked slow reader. Reconnection is normal. Disconnect leaves durable
inference running; explicit cancel controls inference. Key/origin revocation or
expired session access closes an open stream after revalidation. Admission is
bounded per node to 100 subscribers globally and 10 per tenant, separately from
inference admission.

Errors are JSON `{"error":{"code":"..."}}`: `401 unauthorized/invalid_session`,
`403 insufficient_scope/forbidden/tenant_inactive/origin_not_allowed`,
`404 not_found`, `409 attempt_changed/not_retryable/stale_retry/attempt_limit`
and stale-attempt/conversation conflicts, `410 session_expired/session_closed/
expired_event_history`, `400 invalid_request/invalid_cursor` or input/idempotency
validation, `413 request_too_large`, `429 rate_limited` with `Retry-After`, and
bounded `503 provider_unavailable/unavailable` or `500 internal_error`. Handle
errors before switching to SSE. Request/auth-failure and per-key/action limits
apply; avoid unbounded reconnect loops. Responses use `Cache-Control: no-store`;
exposed headers are request ID and retry hint. Provider/accounting status remains
a privileged local/domain operation.

The privileged opt-in acceptance runner pins its OpenRouter model/provider route and
uses a persistent tenant-bound cumulative cap. A browser capability or ordinary job
cannot supply that execution authority. The selected model is separate from a validated
provider-reported model receipt; unknown model/usage/cost remains unknown. These safe
request receipts are privileged accounting, outside the public SSE contract.

## Future merchant companion (Plan 2 discussion)

This is a backend requirements handoff, not an implemented staff bridge or
permission to execute commerce mutations. The shared presentation is reusable;
product-owner sessions and public widget keys grant no merchant authority.
Refresh these requirements against both repositories before planning execution.

| Area / owner | Current capability and exact gap | Required future UI contract and acceptance |
| --- | --- | --- |
| Principal / Rails + Phoenix | Rails owns staff/store roles; Phoenix currently has global product owners and public chat. No Phoenix merchant principal or authenticated bridge exists. | Confirm a current server-bound person/store/tenant before mount; deny anonymous, ordinary, foreign-store/tenant and owner impersonation. DOM flags and route visibility confer no scope. |
| Bootstrap / Rails | Native human JWT, active signed HttpOnly refresh session, explicit store header, exact HTTPS issuer/Origin, nonce and configured integration binding are required. API keys/delegated OAuth cannot bootstrap. | Define trusted host/server activation, checking/confirmed/denied states and HTTPS acceptance. The HTTP loopback simulation cannot pass this gate; no default grants or browser integration credential. |
| OAuth / Rails + Phoenix | Only an active existing store OAuth manager with application ability and a nonempty permission intersection can connect. The public client needs exactly its configured callback and no `_all` scope. Old configured Phoenix frame/callback targets are absent. | Design new versioned callback/consent, per-person grant storage and reconnect/recovery. Keep OAuth material and company credentials server-side; deny missing/expired/revoked grants. |
| Tenant/trust mapping / both | Rails validates a UUID-shaped tenant binding; Phoenix issues `ten_` IDs. Current validators and retired frame URLs do not form a working bridge. | Agree a versioned mapping, issuer/audience/nonce/key rotation and provisioning/rollback contract. Test wrong/replayed binding and concurrent redemption; do not loosen a validator as an implicit migration. |
| Conversation/stream authority / Phoenix + Rails | Rails assertion redemption is transactional/single-use, with 60-second assertions and delegation at most 15 minutes bounded by native refresh. Later authorization reloads staff, client, session and matching person/resource grant. Phoenix's owner cookie slot is not staff delegation. | Bind merchant conversation, stream pages, queued claims and each MCP dispatch to current authority; recheck after waits/locks. Logout, store change, refresh/grant/delegation revocation and expiry must stop authorized continuation, independent of hidden UI or stale cookies. |
| Tools/approval / Rails + Phoenix | Phoenix currently exposes only its two read-only product tools. Rails has one qualified mutation: nondefault stock-location `admin_name`, with current `read_stock`/`write_settings`, native ability and exact actor/delegation/grant/action/resource approval binding. | Define a separate versioned merchant tool/capability contract and honest approval preview. Cover stale approval/version, duplicate dispatch, races, expiry and revocation. Other commerce mutations remain unavailable. |
| Receipts/unknown effects / Rails + frontend | Qualified execution preserves atomic effect/version receipts; executing projects as unknown. A currently authorized actor may read a receipt within the same store/application, even if another actor executed it. | Distinguish pending, applied, refused, expired and unknown; reconcile the initiating operation without blind retry. Trace access and integration keys cannot grant operation authority. |
| Presentation/privacy/cost / both + host | S5 proves only local native route/overlay/lifecycle presentation. There is no production global mount or live merchant transport. Safe public SSE excludes private tool/provider payloads; unknown usage/cost stays null. | Select a verified native host slot and teardown contract, domain-specific staff prompts, safe permission-scoped receipts and bounded stream/error recovery. Test keyboard/mobile overlays, no secrets/transcripts in diagnostics, no model/caller authority escalation and no duplicate paid/commerce effect. |

Source review routes in Rails: `admin_assistant/bootstrap_controller.rb`,
`admin_assistant/{configuration,delegations,mcp_request,operations,qualified_operation}.rb`,
its native authorization concern and the delegation/guard/boundaries/atomicity/
native-revocation/MCP integration tests. Phoenix review routes are `OwnerPreview`,
`ChatStream`, `Chat`, `Assistant` and provider/execution guards. Trust provisioning,
live providers, deployment and production acceptance require separate scope.

Two independent onboarding backlogs remain separate from merchant Plan 2:

- Core owner setup deliberately leaves provider/commerce credentials, OAuth import,
  provisioning, sync dispatch and recovery in private native operations. A future
  browser onboarding design needs its own credential and recovery contract.
- Rails `WidgetInstallSmoke` still expects retired `/widget/v1/embed.js` and
  `/api/v1/widget/config` with legacy parent-origin headers. It is unused by the
  new v2 mount and cannot prove v2 readiness. Future installation smoke must
  explicitly version module/mount/config/actual-Origin validation, without a
  legacy fallback or new browser credential grant.

## Retention

| Data | Limit |
| --- | --- |
| Redacted conversation messages and same-session summary | Conversation expiry, at most 7 days |
| Durable SSE detail | Conversation expiry, at most 7 days |
| Retrieval traces | 30 days |
| Safe run/request metadata, usage events and integration events | 90 days |

Conversation reads/mutations/replay reject expired sessions before pruning.
Scoped bounded pruning clears all summary fields and short-lived message/event
detail under lifecycle locks, reconciling pending accounting before deleting turns.
Dependent events drain within the event budget before user-message/turn deletion;
scoped continuation jobs make progress without waiting for the next daily sweep.
The lean session identity can remain for retained retrieval provenance. Run/request
accounting has no conversation-detail FK and survives until its own 90-day prune.
The acceptance ledger retains content-free commitments independently of 90-day request
pruning so a restart or pruning cannot reset the paid cap.
Malformed explicit tenant scope fails before worker/context pruning. Aggregates and action-audit
policy remain separate. No permanent full transcripts, cross-session accepted
memory or workflow snapshots remain in the active backend. Never log raw messages,
prompts, credentials, provider/tool payloads or full request/response bodies.
See [operations](operations.md#debugging) for redacted correlation/recovery.
