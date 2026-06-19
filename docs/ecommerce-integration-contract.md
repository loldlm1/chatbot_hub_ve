# E-Commerce Integration Contract

This is the MVP read-only contract custom e-commerce projects should implement
so **Agentic Assistant Platform VE** can sync catalog/policy data and query live
facts. `AgenticAssistantPlatformVe` remains the current Phoenix runtime namespace during
Phase 54.

Phase 55 renames this public integration contract without keeping old route or
header aliases while the system remains development/staging-only. The target
contract path/header are `/agentic-assistant-platform/v1/*` and
`X-Agentic-Assistant-Platform-Timestamp`. Spree Store VE must be updated in the
same phase so staging reads continue to work.

The first implementation example will be Spree Store VE, but the contract must remain framework-neutral.

The platform calls these endpoints as an outbound server-to-server client.
Browser chat requests never call these endpoints directly.

## End-To-End Onboarding Flow

Use this flow when connecting a new storefront to the platform. It is written
for human operators and for future agentic integration tasks working in an
external e-commerce codebase.

### Platform Operator Setup

1. Create the tenant in `/admin/tenants`.
2. Open the tenant detail page and add each storefront origin under **Widget origins**. Use the exact scheme and host, for example `https://store.example.com`.
3. Open **API keys** and create a `widget` token. The raw widget token is shown once. Store it in the storefront configuration and do not expect to retrieve it later.
4. In the source e-commerce admin, create a read-only platform integration token for this storefront. The source e-commerce system owns token creation and revocation.
5. Open **Connections** and create an e-commerce connection. Paste the source-owned bearer token once in the `Bearer token` field. The platform stores it encrypted at rest and never renders it again.
6. Set the connection `source_store_id` to the stable store reference that the source e-commerce backend will include in webhook payloads.
7. Optional but recommended: open **API keys** and create an `integration` token scoped to `integration:catalog:events` for store-to-platform catalog webhooks. The raw token is shown once and must be stored only in the e-commerce backend.
8. Open **Sync runs** and enqueue catalog sync after the connection shows a stored credential.
9. Open **Catalog** and **RAG** to confirm products and product chunks are available. Reindex products or the tenant if the RAG status is stale.
10. Open **Widget experience**, adjust safe appearance settings, check the iframe preview, and copy the install snippet.
11. Install the snippet in the storefront layout, usually near the end of `<body>`.

Minimal widget snippet shape:

```html
<script
  async
  src="https://agentic-assistant.example.com/widget/v1/embed.js"
  data-tenant-public-id="ten_abc123"
  data-widget-token="aapv_wgt_one_time_revealed_token"
></script>
```

### E-Commerce Developer Setup

1. Implement the read-only endpoints listed in this contract under the active platform contract path `/agentic-assistant-platform/v1`. Phase 55 does not keep the old contract path as an alias.
2. Add a source-admin flow that creates read-only platform bearer tokens, shows the raw value once, stores only a digest or equivalent verification data, and supports revocation/rotation.
3. Require server-side bearer authentication on every contract endpoint except a deliberately public health endpoint if your deployment policy allows it.
4. Return product pages with stable `external_id`, pagination context, `updated_at`, and `checksum` values so the platform can perform idempotent sync.
5. Keep product URLs absolute when possible so widget citation chips can link shoppers to product pages.
6. Implement `POST /agentic-assistant-platform/v1/live-facts` as a read-only query for volatile price, stock, availability, and purchasability. It must not create carts, orders, checkouts, or product mutations.
7. Redact bearer tokens and customer content from e-commerce logs, errors, telemetry, and exception reports.
8. If webhook callbacks are enabled, store the platform-created `integration:catalog:events` token server-side and send only compact catalog event signals to the platform.
9. Add the widget script only with the browser-safe widget token. Never put server-to-server e-commerce or platform integration tokens in HTML or JavaScript.
10. Test from the real staging storefront origin because widget session and message requests are origin-locked.

### Credential Boundaries

| Credential | Used By | Stored In Platform | Browser Exposed | Notes |
| --- | --- | --- | --- | --- |
| Widget token | Storefront browser to platform widget API | Digest only | Yes, by design | Low-privilege token tied to tenant origin checks. |
| E-commerce integration token | Platform server to e-commerce contract API | Encrypted at rest | Never | Created and revoked by the source e-commerce admin; pasted once into the platform connection form. |
| Platform integration API key | E-commerce backend to platform webhook API | Digest only | Never | Created in platform admin with `integration:catalog:events`; installed server-side in the source backend. |
| External env fallback token | Platform server to e-commerce contract API | No raw token; env var name only | Never | Compatibility path for external providers that cannot yet create source-owned admin tokens. |
| Admin/operator session | Internal admin UI | Session token digest | Browser cookie only | Used only for authenticated operators. |

The normal Spree Store VE path is the e-commerce integration token. `SPREE_STORE_TOKEN`
or any similar runtime env var is a compatibility fallback, not the preferred
long-term onboarding UX for stores that can manage their own integration tokens.

For Phase 56 staging, the Rails-backed Spree Store VE connection may use
`SPREE_STORE_TOKEN` as a runtime-env fallback so the Phoenix release can verify
catalog/RAG/search behavior without printing or storing a raw source token in
seed output. That fallback is server-side only and should be replaced by the
normal source-owned read-only token flow when the Spree admin onboarding path is
ready.

## Staging QA Checklist

- `/admin/tenants` can create the tenant and redirect to tenant setup.
- Tenant detail page has the staging storefront origin configured and active.
- API keys screen shows the raw widget token only once.
- Connection settings show `Stored credential` or an intentional external env fallback state.
- E-commerce health/profile/product endpoints respond from the platform server.
- Catalog sync imports products without raw token or provider payload leaks.
- RAG page shows indexed chunks for synced products.
- Storefront loads `/widget/v1/embed.js`; the iframe URL does not contain a token.
- Widget session starts only from allowed origins and rejects disallowed origins.
- A product question returns a grounded answer when catalog/RAG data exists.
- Product citation links open storefront product URLs safely.

## Security

Browser chat requests do not use this backend token. Storefront browsers use a separate low-privilege widget token.

Server-to-server requests from the platform to the e-commerce project use:

```http
Authorization: Bearer <integration_token>
X-Agentic-Assistant-Platform-Timestamp: 2026-05-07T00:00:00Z
X-Idempotency-Key: tenant-event-id
```

The integration token is server-only. It must never be sent to storefront browsers, templates, LiveView assigns, JavaScript payloads, logs, telemetry, or errors.

The platform stores source-owned e-commerce credentials encrypted at rest with
`AGENTIC_ASSISTANT_PLATFORM_CREDENTIALS_KEY`. Public context reads and admin pages redact the
credential field; only server-side outbound e-commerce clients resolve it.
Operators rotate credentials by replacing the token in the platform connection form
and revoking the old token in the source e-commerce admin.

For callbacks into the platform, the platform infers tenant identity from its own
integration token digest. Request params are not trusted for tenant identity.

For server-side storefront search, the Next.js server may call the platform with
a platform-owned `integration` token that has `integration:catalog:read`. That
token is still server-only and must not be sent to the browser.

## Troubleshooting

- **Widget does not load**: confirm the tenant is active, widget settings are enabled, the script includes `data-tenant-public-id`, and the script `src` points to the platform.
- **Session request is unauthorized**: confirm the widget token is a `widget` token, not an integration/admin token, and that it has not been revoked.
- **CORS or iframe origin failure**: add the exact storefront origin on the tenant detail page. `https://store.example.com` and `https://www.store.example.com` are different origins.
- **No catalog products after sync**: check the connection base URL, credential state, whether the source token is still active, and whether product pagination returns `has_more`/`next_cursor` correctly.
- **E-commerce returns unauthorized**: rotate the connection credential in the platform, revoke the old token in the source e-commerce admin, and confirm the source endpoint accepts the new bearer token.
- **Products sync repeatedly**: verify stable `external_id`, `updated_at`, and `checksum` values.
- **RAG has stale or missing chunks**: open the tenant RAG admin page and enqueue tenant/product reindex after catalog sync.
- **Storefront server search returns no products**: confirm the token is an
  `integration` token with `integration:catalog:read`, the tenant is active,
  catalog products are active, and RAG chunks or catalog searchable text have
  been rebuilt after sync.
- **Answers have no product chips**: confirm product URLs exist, RAG retrieval found products, and grounding metadata includes public citations.
- **Widget preview works but storefront does not**: preview mode uses safe server config; storefront mode also requires a valid widget token and an allowed parent origin.
- **Widget is disabled**: enable it in **Widget experience** for the tenant.

## E-Commerce Side Endpoints

```http
GET /agentic-assistant-platform/v1/health
GET /agentic-assistant-platform/v1/profile
GET /agentic-assistant-platform/v1/catalog/products?cursor=...&updated_after=...
GET /agentic-assistant-platform/v1/catalog/products/:id
GET /agentic-assistant-platform/v1/policies
POST /agentic-assistant-platform/v1/live-facts
```

`POST /agentic-assistant-platform/v1/live-facts` is a read/query endpoint. It accepts product IDs or SKUs and returns current stock, price, and availability facts.

Live facts are volatile commerce facts that should be queried near answer time instead of treated as permanently stored catalog truth. Examples include current price, stock, available quantity, purchasability, and availability. The endpoint uses `POST` only because the request can carry a structured product/SKU list; it must not mutate the commerce system.

The platform should keep live-facts requests bounded. Phase 7 enriches at most 5 retrieved products and requires the platform caller to provide a server-side runtime integration token explicitly. Browser widget clients never call this endpoint directly and never receive the integration token.

### Optional Price Reference Fields

Stores that price products in local currency may include a safe read-only
reference price so the assistant can answer budget questions such as "menos de
20 USD" without guessing an exchange rate.

These fields are optional and backward-compatible. If omitted, the platform treats
`currency`/`price` or `currency`/`price_min`/`price_max` as the only connected
price facts.

- `reference_currency`: reference currency code, for example `USD`.
- `reference_price`: live-facts reference price for the current product price.
- `reference_price_min`: catalog reference price matching `price_min`.
- `reference_price_max`: catalog reference price matching `price_max`.
- `exchange_rate`: local `currency` units per one `reference_currency` unit.
  For example, with `currency: "VES"` and `reference_currency: "USD"`, the
  value is VES per 1 USD.
- `exchange_rate_updated_at`: ISO-8601 timestamp for the exchange-rate value.
- `price_updated_at`: ISO-8601 timestamp for the product price itself when the
  source can provide it.

These fields must remain informational. They must not create carts, orders,
checkouts, product mutations, reservations, payment quotes, or any other
commerce mutation.

For catalog product payloads, use `reference_price_min` and
`reference_price_max` so they line up with `price_min` and `price_max`. For
`POST /live-facts` responses, use `reference_price` because each live fact
represents one current product price.

If a source includes reference-pricing fields in catalog product payloads, its
`checksum` should change when those catalog fields change. Fresh storefront
answering should still prefer `POST /live-facts` because exchange rates and
local prices are volatile.

## Response Examples

Example files live under `priv/examples/ecommerce_contract/`.

- `health.json`: health status and contract version.
- `profile.json`: basic store metadata and contract version.
- `product_page.json`: product list plus pagination context.
- `product.json`: product detail.
- `policies.json`: simple policy documents.
- `live_facts_request.json`: read-only live facts query body.
- `live_facts_response.json`: current volatile product facts.
- `catalog_sync_request_event.json`: store-to-platform full catalog sync signal.
- `catalog_product_updated_event.json`: store-to-platform focused product sync signal.
- `catalog_product_deleted_event.json`: store-to-platform soft-delete signal.

## Profile Fields

Keep profile metadata intentionally small for MVP:

- `contract_version`
- `store_id`
- `name`
- `url`
- `locale`
- `currency`
- `metadata`

## Product Pagination Fields

Product pages should include the full pagination context when available:

- `next_cursor`
- `previous_cursor`
- `has_more`
- `page_size`
- `total_count`

`total_count` can be omitted or `null` if the e-commerce platform cannot provide it cheaply.

## Excluded From MVP

- Cart creation.
- Checkout mutation.
- Order mutation.
- Product mutation in the e-commerce.
- Support handoff actions.

Those actions require a later contract version and a separate security review.

## Canonical Product Fields

- `external_id`
- `variant_ids`
- `locale`
- `slug`
- `name`
- `description`
- `sku`
- `categories`
- `tags`
- `options`
- `status`
- `purchasable`
- `in_stock`
- `currency`
- `price_min`
- `price_max`
- `reference_currency` (optional)
- `reference_price_min` (optional)
- `reference_price_max` (optional)
- `exchange_rate` (optional)
- `exchange_rate_updated_at` (optional)
- `price_updated_at` (optional)
- `popularity_score`
- `updated_at`
- `checksum`
- `url`
- `image_urls`
- `metadata`

## Platform-Side Catalog Webhooks

These callbacks update the platform's derived read model only. They are optional
because polling/manual sync can still work, but they are recommended once a
source store can call the platform.

Webhook payloads are signals, not trusted catalog writes. For product-updated
events, the platform stores the event and later fetches the current product through
the outbound e-commerce contract using the encrypted connection credential.

Authentication:

```http
Authorization: Bearer <platform_integration_token>
X-Idempotency-Key: source-event-uuid
X-Agentic-Assistant-Platform-Timestamp: 2026-05-11T13:00:00Z
Content-Type: application/json
```

- The token must be a platform `integration` API key with `integration:catalog:events`.
- `X-Idempotency-Key` is required and unique per tenant.
- `X-Agentic-Assistant-Platform-Timestamp` is required for replay protection. The default
  allowed clock skew is 5 minutes.
- Payload `occurred_at` is required and records when the source-store event
  happened. The header timestamp records request freshness.
- Tenant identity comes from the token digest, not from request params.
- Payloads must not include raw tokens, customer data, carts, orders, or full
  product dumps.

Implemented catalog webhook paths:

```http
POST /api/v1/integrations/catalog/sync-request
POST /api/v1/integrations/catalog/product-updated
POST /api/v1/integrations/catalog/product-deleted
```

Reserved future policy callback path:

```http
POST /api/v1/integrations/policies/updated
```

## Platform-Side Storefront Search

This endpoint is for the Next.js server only. It gives the storefront server a
narrow read-only way to query the platform's derived catalog/RAG index while
Rails remains the commerce source of truth.

```http
POST /api/v1/storefront/search
Authorization: Bearer <platform_integration_token>
Content-Type: application/json
```

- The token must be a platform `integration` API key with
  `integration:catalog:read`.
- The endpoint is not in the widget CORS pipeline and is not browser-callable.
- Tenant identity comes from the token digest, not from request params.
- The endpoint does not call Rails, LLM providers, or embedding downloads in the
  request path. It uses the local Phoenix catalog/RAG projection with query
  embeddings disabled.
- Responses are browser-safe if the Next.js server forwards them to UI code:
  product titles, safe URLs/images, external product IDs/SKUs, price display
  fields, stock/purchasability flags, retrieval mode, query, limit, and count.
- Responses must not include database IDs, connection setting IDs, token
  prefixes or digests, raw metadata, prompts, provider payloads, hidden
  reasoning, or credentials.

Request:

```json
{
  "query": "franela algodon",
  "limit": 5
}
```

`query` is required, trimmed, capped at 200 characters, and must include at
least two alphanumeric characters. `limit` is optional and capped at 5.

Success:

```json
{
  "search": {
    "query": "franela algodon",
    "limit": 5,
    "result_count": 1,
    "retrieval_mode": "lexical"
  },
  "results": [
    {
      "title": "Franela basica de algodon",
      "external_id": "prod_franela_algodon",
      "sku": "SKU-FRANELA",
      "url": "https://store.example.com/products/franela",
      "image_url": "https://store.example.com/images/franela.jpg",
      "price_usd": "USD 8.90",
      "retrieval_mode": "lexical"
    }
  ]
}
```

Errors use the normal JSON error envelope:

```json
{
  "error": {
    "code": "invalid_query",
    "message": "Query is invalid"
  }
}
```

### Catalog Sync Request

Use this when the source store knows the catalog changed but does not want to
send a product-specific event.

```http
POST /api/v1/integrations/catalog/sync-request
```

```json
{
  "event_type": "catalog.sync_request",
  "source": "spree_store_ve",
  "source_store_id": "spree-main-ve",
  "occurred_at": "2026-05-11T13:00:00Z",
  "metadata": {
    "reason": "bulk_catalog_import"
  }
}
```

The platform responds quickly with `202 Accepted` after the event is stored and the
sync worker is enqueued.

### Product Updated

```http
POST /api/v1/integrations/catalog/product-updated
```

```json
{
  "event_type": "catalog.product_updated",
  "source": "spree_store_ve",
  "source_store_id": "spree-main-ve",
  "external_id": "prod_123",
  "sku": "SKU-123",
  "occurred_at": "2026-05-11T13:00:00Z",
  "metadata": {
    "reason": "admin_update"
  }
}
```

The platform maps `source + source_store_id` to exactly one active tenant-owned
connection, then fetches `external_id` from the source contract in an Oban job.

### Product Deleted

```http
POST /api/v1/integrations/catalog/product-deleted
```

```json
{
  "event_type": "catalog.product_deleted",
  "source": "spree_store_ve",
  "source_store_id": "spree-main-ve",
  "external_id": "prod_123",
  "occurred_at": "2026-05-11T13:00:00Z",
  "metadata": {
    "reason": "deleted_or_unpublished"
  }
}
```

The platform soft-deletes the local derived product and marks related RAG chunks
deleted/skipped. Missing local products are treated as idempotent ignored
events.

Success response shape:

```json
{
  "event": {
    "id": "int_evt_abc123",
    "event_type": "catalog.product_updated",
    "status": "accepted",
    "duplicate": false,
    "received_at": "2026-05-11T13:00:03Z"
  }
}
```

Duplicate idempotency keys return `202 Accepted` with `"duplicate": true` and
do not enqueue another worker.

Stable error codes include:

- `unauthorized`
- `insufficient_scope`
- `missing_timestamp`
- `invalid_timestamp`
- `stale_timestamp`
- `missing_idempotency_key`
- `invalid_event`
- `missing_external_id`
- `connection_not_found`
