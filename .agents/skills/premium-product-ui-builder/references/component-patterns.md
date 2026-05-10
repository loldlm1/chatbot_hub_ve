# Component Patterns

Use these patterns as defaults before inventing custom UI.

## Common Patterns

### Card

Use for compact content with a clear action or summary.

Must handle:
- title
- body/content
- optional media
- actions
- loading/empty/error states

### Sheet / Drawer

Use for contextual workflows that should not fully replace the page.

Good for:
- cart assistant
- chatbot
- filters
- product comparison
- account quick actions

Rules:
- escape closes when safe
- focus is managed
- background is not accidentally interactive if modal
- mobile layout is full-width or bottom sheet when appropriate

### Dialog / Modal

Use for focused decisions or blocking confirmations.

Avoid for long browsing or repeated interactions.

### Popover

Use for lightweight contextual details or controls.

Avoid using popovers for critical flows on mobile unless behavior is tested.

### Command Menu

Use for search, navigation, or power-user workflows.

### Tabs

Use when sections are siblings and users do not need to compare all content at once.

### Accordion

Use for progressive disclosure, FAQ, policy details, or compact mobile content.

### Data Table

Use when users need scanning, filtering, sorting, comparison, or bulk actions.

Must handle:
- empty state
- loading state
- pagination or virtualized rows
- responsive strategy
- keyboard behavior if interactive

### Chat Thread

Use for conversational UI.

Must handle:
- user messages
- assistant messages
- streaming state
- failed messages
- retries
- tool status
- attachments if supported
- human handoff if supported

## Pattern Selection Rule

Prefer the pattern that allows the user to complete the task with the least surprise.

If a component becomes too complex, split it into:
- shell/container
- header
- content body
- controls
- state components
- item/card subcomponents
- integration adapter
