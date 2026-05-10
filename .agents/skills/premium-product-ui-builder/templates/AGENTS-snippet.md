# UI/UX Agent Rules

Use the `premium-product-ui-builder` skill for any frontend UX/UI work, including components, pages, widgets, ecommerce flows, chatbot UI, dashboards, forms, modals, and design-system changes.

Frontend work must be:

- production-grade
- accessible
- responsive
- themeable
- state-complete
- compatible with the existing stack
- consistent with existing project tokens and components

For embeddable ecommerce widgets, always consider:

- isolated styles
- small bundle size
- script-tag integration
- Shadow DOM/iframe/scoped CSS strategy
- theme overrides per store
- mobile safe-area behavior
- z-index conflicts
- no host-page CSS pollution
- no exposed secrets
- initialization and teardown API

For AI/chat UI, always design:

- streaming states
- tool-call states
- retry/error states
- rate-limit/degraded states
- product recommendation cards
- human handoff
- accessible keyboard/focus behavior
