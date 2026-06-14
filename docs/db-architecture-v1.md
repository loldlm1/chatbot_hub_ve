# DB Architecture V1

This document is the first DB-oriented map for the Agentic Assistant Platform VE
organization work. It complements `docs/organization-tenant-model.md`, which is
the product/domain vocabulary.

## Product Architecture Versus DB Architecture

Product architecture explains ownership areas such as Core, Assistant,
E-commerce vertical, and Clients.

DB architecture explains durable records, relationships, constraints, and query
scope rules. Phase 54 should keep these two views separate so implementation
agents can make narrow changes without importing unrelated mall, checkout, or
Flutter API scope.

## Phase 54 Tables

### organizations

Owns organization identity for malls, franchises, and similar groups.

Expected fields:

- `public_id`, unique, `org_` prefix
- `name`
- `status`: `active`, `disabled`, `suspended`
- `kind`: initially values such as `mall`, `franchise`, `network`, `other`
- `settings`, JSON map
- `metadata`, JSON map

Indexes:

- unique `public_id`
- `status`
- `kind`

### organization_tenants

Join table for many-to-many organization/tenant membership.

Expected fields:

- `organization_id`
- `tenant_id`
- `relationship_type`: `member`, `franchise`, `anchor`, `managed`
- `status`: `active`, `disabled`
- `display_order`
- `metadata`

Constraints:

- foreign keys to `organizations` and `tenants`
- unique `organization_id, tenant_id`
- indexed `tenant_id` for reverse lookup

Do not replace this table with `tenants.organization_id`.

### organization_origins

Allowed browser origins for organization widgets.

Expected fields:

- `organization_id`
- `origin`
- `status`: `active`, `disabled`

Constraints:

- unique `organization_id, origin`
- normalized origin format

### agentic_assistants

Role-specific assistant records.

Expected fields:

- `public_id`, unique, `asst_` prefix
- `scope_type`: `tenant`, `organization`
- `tenant_id`, nullable
- `organization_id`, nullable
- `role`: `tenant_ecommerce`, `organization_catalog`
- `name`
- `status`: `active`, `disabled`
- `default_knowledge_scope_id`, nullable until scopes exist
- `settings`
- `metadata`

Constraints:

- exactly one of `tenant_id` or `organization_id` is present
- `tenant_id` required when `scope_type = 'tenant'`
- `organization_id` required when `scope_type = 'organization'`
- role and status check constraints

### assistant_expertise_profiles

Generalized bounded expertise for any assistant role.

This table should copy the safety shape of `tenant_assistant_profiles` without
turning profile text into an unrestricted prompt editor.

It must not store credentials, product facts, SKUs, exact stock, exact prices,
provider behavior, raw prompts, or global system rules.

### knowledge_scopes

Named retrieval scopes for assistants.

Expected fields:

- `public_id`, unique, `ks_` prefix
- `organization_id`, nullable for tenant-only future scopes
- `name`
- `status`: `active`, `disabled`
- `visibility`: `private`
- `settings`
- `metadata`

### knowledge_scope_tenants

Join table for tenants included in a knowledge scope.

Expected fields:

- `knowledge_scope_id`
- `tenant_id`
- `status`: `active`, `disabled`
- `priority`
- `metadata`

Constraints:

- unique `knowledge_scope_id, tenant_id`
- context-level validation that organization scopes include only tenants that
  belong to the organization

### organization_widget_settings

Organization widget appearance and runtime settings.

Expected fields:

- `organization_id`
- `assistant_id`
- enabled flag
- safe appearance fields similar to tenant widget settings
- runtime profile and route settings where needed
- `metadata`

Settings must not expose internal prompt text, provider config, credentials, or
tool payloads to browser config.

### organization_widget_keys

Organization widget credentials.

Expected fields:

- `organization_id`
- `name`
- `token_prefix`
- `token_digest`
- `scopes`
- `status`: `active`, `revoked`
- expiration, rotation, and last-used metadata
- `metadata`

Raw tokens are shown once and never persisted.

## Existing Tables That Remain Authoritative

- `tenants`: store/widget isolation boundary.
- `tenant_origins`: tenant widget origins.
- `api_keys`: tenant widget/integration/admin keys.
- `ecommerce_connection_settings`: outbound source-system connections.
- `catalog_products`: tenant-scoped derived catalog read model.
- `rag_chunks`: tenant-scoped retrieval chunks.
- `widget_settings`: tenant widget settings.
- `tenant_assistant_profiles`: compatibility profile for the current tenant
  assistant until generalized assistant profiles are proven.
- `chat_sessions`, `chat_messages`, `chat_turns`: current tenant chat runtime
  storage, extended later for assistant ownership.

## Scoped Query Rules

- Tenant contexts must keep exact tenant filters.
- Organization contexts must filter by organization ID and active membership.
- Assistant runtime scopes must be server-derived, never browser-supplied.
- Cross-tenant RAG must load tenant IDs from active knowledge scope membership.
- Live facts must resolve credentials server-side from each product's owning
  `ecommerce_connection_setting`.
- Public widget responses may include safe store display labels, but never
  tenant database IDs, organization database IDs, connection IDs, token prefixes,
  digests, raw metadata, provider bodies, tool args, or credentials.

## Out Of Scope

The V1 DB map does not add tables for carts, checkout, payments, orders,
product mutations, reservations, support handoff, or Flutter-specific API
sessions.
