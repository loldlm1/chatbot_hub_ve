# Organization And Tenant Model

This document defines Phase 54 platform terms for Agentic Assistant Platform VE.
It is the vocabulary contract for code, docs, tests, and future agents.

## Core Terms

### Organization

An `Organization` is a platform-level group such as a mall, franchise, network,
or operator group. It can contain many tenants, and a tenant can belong to many
organizations.

An organization owns:

- organization display identity
- organization allowed origins for organization widgets
- organization-scoped agentic assistants
- organization assistant knowledge scopes
- future organization admin users and API access

### Tenant

A `Tenant` is the existing store or assistant isolation boundary. It owns
tenant-scoped widget settings, widget origins, tenant API keys, chat sessions,
catalog products, RAG chunks, usage, audit, and e-commerce connections.

Do not add `tenants.organization_id`. Membership is many-to-many through an
organization/tenant join table.

### Connection

A `Connection` is not a tenant. It is the existing e-commerce integration
concept represented by `Ecommerce.ConnectionSetting`.

A connection owns:

- provider, such as `spree_store_ve` or `custom`
- base URL
- source store ID
- encrypted server-side credential
- health and sync metadata
- live-facts access

For MVP, one tenant may have one Spree connection, but the concepts remain
separate because a tenant can later use multiple source systems.

### Agentic Assistant

An `Agentic Assistant` is a role-specific runtime assistant. The first roles
are:

- `tenant_ecommerce`: the current tenant/storefront product assistant.
- `organization_catalog`: an organization assistant that can search across
  allowed tenant catalogs.

The model should allow more roles later without changing tenant or organization
ownership rules.

### Knowledge Scope

A `Knowledge Scope` is the explicit allowlist of tenant catalogs an assistant
may search. It is a security boundary, not only a retrieval setting.

Rules:

- Tenant assistants default to their own tenant.
- Organization assistants can search only tenants in their knowledge scope.
- Organization knowledge scopes can include only tenants that belong to that
  organization.
- Disabled organizations, assistants, scopes, or memberships cannot authorize
  retrieval.
- Agentic Workflow Builder artifacts may declare the
  `explicit_knowledge_scope_only` policy, but they cannot include tenant IDs,
  tenant public IDs, tenant allowlists, or global tenant search flags as
  authority.
- Runtime allowed tenant IDs are derived from the trusted organization
  assistant `RuntimeScope` and active knowledge-scope memberships, not from
  model output, workflow sidecars, compiled artifacts, tool-call arguments, or
  browser payloads.

### Organization Widget

An organization widget is a private embeddable assistant for an organization.
It is separate from the existing tenant widget.

It must require:

- organization public ID
- organization widget token
- allowed parent origin
- active organization
- active organization assistant
- enabled organization widget settings

The organization widget must not reuse tenant widget credentials to impersonate
tenant widgets.

## Admin And Client Boundaries

Phoenix owner admin remains the platform-owner surface. It manages
organizations, tenants, scopes, assistants, diagnostics, and one-time token
handoff.

The future Flutter app is intentionally out of Phase 54 API scope. Future phases
will decide whether it uses REST, GraphQL, or a hybrid API. Expected ownership:

- Phoenix platform owns organization admins, assistant settings, RAG scope,
  usage, audit, and organization widget configuration.
- Rails/Spree e-commerce systems own store commerce admin, product mutations,
  stock management, orders, and other source-of-truth commerce operations.

Phase 54 should reserve the model for that split without building the Flutter
API.

## Cross-Tenant RAG Flow

Organization assistant retrieval follows this shape:

```text
Organization widget request
  -> organization widget auth
  -> resolve organization assistant
  -> load active knowledge scope
  -> load active tenant memberships in that scope
  -> search only those tenant catalog/RAG rows
  -> group results by owning tenant connection for live facts
  -> return safe product citations with source store context
```

No request may pass raw tenant IDs from the browser and use them as authority.
The server derives allowed tenant IDs from the authenticated organization
assistant scope.
