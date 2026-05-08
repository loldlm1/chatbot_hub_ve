# E-Commerce Integration Contract

This is the MVP read-only contract custom e-commerce projects should implement so `ChatbotHubVe` can sync catalog/policy data and query live facts.

The first implementation example will be Spree Store VE, but the contract must remain framework-neutral.

## Security

Browser chat requests do not use this backend token. Storefront browsers use a separate low-privilege widget token.

Server-to-server requests use:

```http
Authorization: Bearer <integration_admin_token>
X-Chatbot-Hub-Timestamp: 2026-05-07T00:00:00Z
X-Idempotency-Key: tenant-event-id
```

The hub infers the tenant from the integration token digest. Request params are not trusted for tenant identity.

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

```http
POST /api/v1/integrations/catalog/sync-request
POST /api/v1/integrations/catalog/product-updated
POST /api/v1/integrations/catalog/product-deleted
POST /api/v1/integrations/policies/updated
```
