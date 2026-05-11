# E-Commerce Integration Contract

This is the MVP read-only contract custom e-commerce projects should implement so `ChatbotHubVe` can sync catalog/policy data and query live facts.

The first implementation example will be Spree Store VE, but the contract must remain framework-neutral.

The hub calls these endpoints as an outbound server-to-server client. Browser chat requests never call these endpoints directly.

## End-To-End Onboarding Flow

Use this flow when connecting a new storefront to the hub. It is written for human operators and for future agentic integration tasks working in an external e-commerce codebase.

### Hub Operator Setup

1. Create the tenant in `/admin/tenants`.
2. Open the tenant detail page and add each storefront origin under **Widget origins**. Use the exact scheme and host, for example `https://store.example.com`.
3. Open **API keys** and create a `widget` token. The raw widget token is shown once. Store it in the storefront configuration and do not expect to retrieve it later.
4. In the source e-commerce admin, create a read-only chatbot-hub integration token for this storefront. The source e-commerce system owns token creation and revocation.
5. Open **Connections** and create an e-commerce connection. Paste the source-owned bearer token once in the `Bearer token` field. The hub stores it encrypted at rest and never renders it again.
6. Open **Sync runs** and enqueue catalog sync after the connection shows a stored credential.
7. Open **Catalog** and **RAG** to confirm products and product chunks are available. Reindex products or the tenant if the RAG status is stale.
8. Open **Widget experience**, adjust safe appearance settings, check the iframe preview, and copy the install snippet.
9. Install the snippet in the storefront layout, usually near the end of `<body>`.

Minimal widget snippet shape:

```html
<script
  async
  src="https://chatbot-hub.example.com/widget/v1/embed.js"
  data-tenant-public-id="ten_abc123"
  data-widget-token="chv_wgt_one_time_revealed_token"
></script>
```

### E-Commerce Developer Setup

1. Implement the read-only endpoints listed in this contract under `/chatbot-hub/v1`.
2. Add a source-admin flow that creates read-only chatbot-hub bearer tokens, shows the raw value once, stores only a digest or equivalent verification data, and supports revocation/rotation.
3. Require server-side bearer authentication on every contract endpoint except a deliberately public health endpoint if your deployment policy allows it.
4. Return product pages with stable `external_id`, pagination context, `updated_at`, and `checksum` values so the hub can perform idempotent sync.
5. Keep product URLs absolute when possible so widget citation chips can link shoppers to product pages.
6. Implement `POST /chatbot-hub/v1/live-facts` as a read-only query for volatile price, stock, availability, and purchasability. It must not create carts, orders, checkouts, or product mutations.
7. Redact bearer tokens and customer content from e-commerce logs, errors, telemetry, and exception reports.
8. Add the widget script only with the browser-safe widget token. Never put the server-to-server e-commerce token in HTML or JavaScript.
9. Test from the real staging storefront origin because widget session and message requests are origin-locked.

### Credential Boundaries

| Credential | Used By | Stored In Hub | Browser Exposed | Notes |
| --- | --- | --- | --- | --- |
| Widget token | Storefront browser to hub widget API | Digest only | Yes, by design | Low-privilege token tied to tenant origin checks. |
| E-commerce integration token | Hub server to e-commerce contract API | Encrypted at rest | Never | Created and revoked by the source e-commerce admin; pasted once into the hub connection form. |
| External env fallback token | Hub server to e-commerce contract API | No raw token; env var name only | Never | Compatibility path for external providers that cannot yet create source-owned admin tokens. |
| Admin/operator session | Internal admin UI | Session token digest | Browser cookie only | Used only for authenticated operators. |

The normal Spree Store VE path is the e-commerce integration token. `SPREE_STORE_TOKEN`
or any similar runtime env var is a compatibility fallback, not the preferred
long-term onboarding UX for stores that can manage their own integration tokens.

## Staging QA Checklist

- `/admin/tenants` can create the tenant and redirect to tenant setup.
- Tenant detail page has the staging storefront origin configured and active.
- API keys screen shows the raw widget token only once.
- Connection settings show `Stored credential` or an intentional external env fallback state.
- E-commerce health/profile/product endpoints respond from the hub server.
- Catalog sync imports products without raw token or provider payload leaks.
- RAG page shows indexed chunks for synced products.
- Storefront loads `/widget/v1/embed.js`; the iframe URL does not contain a token.
- Widget session starts only from allowed origins and rejects disallowed origins.
- A product question returns a grounded answer when catalog/RAG data exists.
- Product citation links open storefront product URLs safely.

## Security

Browser chat requests do not use this backend token. Storefront browsers use a separate low-privilege widget token.

Server-to-server requests from the hub to the e-commerce project use:

```http
Authorization: Bearer <integration_token>
X-Chatbot-Hub-Timestamp: 2026-05-07T00:00:00Z
X-Idempotency-Key: tenant-event-id
```

The integration token is server-only. It must never be sent to storefront browsers, templates, LiveView assigns, JavaScript payloads, logs, telemetry, or errors.

The hub stores source-owned e-commerce credentials encrypted at rest with
`CHATBOT_HUB_CREDENTIALS_KEY`. Public context reads and admin pages redact the
credential field; only server-side outbound e-commerce clients resolve it.
Operators rotate credentials by replacing the token in the hub connection form
and revoking the old token in the source e-commerce admin.

For optional future callbacks into the hub, the hub will infer tenant identity from its own integration token digest. Request params are not trusted for tenant identity.

## Troubleshooting

- **Widget does not load**: confirm the tenant is active, widget settings are enabled, the script includes `data-tenant-public-id`, and the script `src` points to the hub.
- **Session request is unauthorized**: confirm the widget token is a `widget` token, not an integration/admin token, and that it has not been revoked.
- **CORS or iframe origin failure**: add the exact storefront origin on the tenant detail page. `https://store.example.com` and `https://www.store.example.com` are different origins.
- **No catalog products after sync**: check the connection base URL, credential state, whether the source token is still active, and whether product pagination returns `has_more`/`next_cursor` correctly.
- **E-commerce returns unauthorized**: rotate the connection credential in the hub, revoke the old token in the source e-commerce admin, and confirm the source endpoint accepts the new bearer token.
- **Products sync repeatedly**: verify stable `external_id`, `updated_at`, and `checksum` values.
- **RAG has stale or missing chunks**: open the tenant RAG admin page and enqueue tenant/product reindex after catalog sync.
- **Answers have no product chips**: confirm product URLs exist, RAG retrieval found products, and grounding metadata includes public citations.
- **Widget preview works but storefront does not**: preview mode uses safe server config; storefront mode also requires a valid widget token and an allowed parent origin.
- **Widget is disabled**: enable it in **Widget experience** for the tenant.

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
