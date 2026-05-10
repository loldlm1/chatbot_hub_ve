# Ecommerce AI Widget Guidelines

This reference is for ecommerce assistant widgets, product recommendation UIs, and AI shopping/support flows.

## Primary Goals

An ecommerce AI widget should:

- help users find, compare, and understand products
- answer policy and order questions quickly
- reduce support burden
- increase conversion without being intrusive
- preserve customer trust
- escalate to humans when needed

## Widget UX Requirements

The widget should be:

- collapsible
- non-invasive
- mobile-safe
- visually compatible with the host store
- fast to open
- clear about being an AI assistant
- interruptible during generation
- able to recover from failed requests
- able to hand off to human support

## Launcher Rules

Launcher should:

- avoid blocking primary ecommerce CTAs
- avoid covering cart/checkout controls
- support bottom-left or bottom-right positioning
- respect safe-area insets on mobile
- expose unread/status indicators only when useful
- be visually noticeable but not aggressive

## Chat States

Design these states:

- closed launcher
- open idle state
- starter prompts
- user typing
- assistant streaming
- tool running
- result cards
- error/retry
- rate limited
- offline/degraded
- handoff to human
- conversation restored

## Starter Prompts

Examples:

- Track my order
- Help me choose a size
- Find a gift under $50
- Compare these products
- What is your return policy?
- Show best sellers
- Talk to a human

## Product Recommendation Cards

Each recommendation should show:

- product image slot
- product name
- price
- availability
- concise match reason
- key attributes as chips
- primary CTA
- secondary CTA: compare, details, save, or ask follow-up

Avoid recommending products without explaining why.

## Tool Status Copy

Translate internal operations into user-friendly status:

- Searching the catalog...
- Checking availability...
- Comparing product details...
- Looking up your order...
- Reviewing return policy...
- Preparing recommendations...
- Connecting you with support...

## Trust and Safety

The assistant should not:

- invent prices or stock status
- guarantee delivery dates without data
- promise refunds or exceptions without policy support
- hide uncertainty
- block checkout
- make irreversible account/order changes without confirmation

## Embedding Strategy

For third-party stores, prefer:

- script-tag loader with async/defer
- isolated widget root
- scoped CSS or Shadow DOM
- CSS variable theme contract
- event-based API
- clear destroy/unmount method
- safe handling of customer/session identifiers
- no exposed server secrets

## Minimal Public API Example

```js
window.ProductAssistant.init({
  storeId: "store_123",
  theme: {
    primary: "#2563eb",
    radius: "14px",
    position: "bottom-right"
  },
  customer: {
    id: "optional_customer_id"
  }
})
```

Also support:

```js
window.ProductAssistant.open()
window.ProductAssistant.close()
window.ProductAssistant.destroy()
window.ProductAssistant.setTheme(theme)
```
