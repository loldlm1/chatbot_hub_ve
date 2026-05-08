# E-Commerce Integration Contract

This is the MVP read-only contract custom e-commerce projects should implement so `ChatbotHubVe` can sync catalog/policy data and query live facts.

The first implementation example will be Spree Store VE, but the contract must remain framework-neutral.

The hub calls these endpoints as an outbound server-to-server client. Browser chat requests never call these endpoints directly.

## Security

Browser chat requests do not use this backend token. Storefront browsers use a separate low-privilege widget token.

Server-to-server requests from the hub to the e-commerce project use:

```http
Authorization: Bearer <integration_token>
X-Chatbot-Hub-Timestamp: 2026-05-07T00:00:00Z
X-Idempotency-Key: tenant-event-id
```

The integration token is server-only. It must never be sent to storefront browsers, templates, LiveView assigns, JavaScript payloads, logs, telemetry, or errors.

For optional future callbacks into the hub, the hub will infer tenant identity from its own integration token digest. Request params are not trusted for tenant identity.

## E-Commerce Side Endpoints

```http
GET /chatbot-hub/v1/health
GET /chatbot-hub/v1/profile
GET /chatbot-hub/v1/catalog/products?cursor=...&updated_after=...
GET /chatbot-hub/v1/catalog/products/:id
GET /chatbot-hub/v1/policies
POST /chatbot-hub/v1/live-facts
```

`POST /chatbot-hub/v1/live-facts` is a read/query endpoint. It accepts product IDs or SKUs and returns current stock, price, and availability facts.

Live facts are volatile commerce facts that should be queried near answer time instead of treated as permanently stored catalog truth. Examples include current price, stock, available quantity, purchasability, and availability. The endpoint uses `POST` only because the request can carry a structured product/SKU list; it must not mutate the commerce system.

The hub should keep live-facts requests bounded. Phase 7 enriches at most 5 retrieved products and requires the hub caller to provide a server-side runtime integration token explicitly. Browser widget clients never call this endpoint directly and never receive the integration token.

## Response Examples

Example files live under `priv/examples/ecommerce_contract/`.

- `health.json`: health status and contract version.
- `profile.json`: basic store metadata and contract version.
- `product_page.json`: product list plus pagination context.
- `product.json`: product detail.
- `policies.json`: simple policy documents.
- `live_facts_request.json`: read-only live facts query body.
- `live_facts_response.json`: current volatile product facts.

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
- `popularity_score`
- `updated_at`
- `checksum`
- `url`
- `image_urls`
- `metadata`

## Optional Hub-Side Callbacks

These callbacks update the hub's derived read model only. They are optional for MVP because polling/manual sync can work first.

They are not part of Phase 3 or Phase 4.

Phase 4 uses internal context-level product sync only. Phase 7 uses the synced product catalog for product RAG and safe citations. It does not expose public/admin callback endpoints and does not sync policies yet.

```http
POST /api/v1/integrations/catalog/sync-request
POST /api/v1/integrations/catalog/product-updated
POST /api/v1/integrations/catalog/product-deleted
POST /api/v1/integrations/policies/updated
```
