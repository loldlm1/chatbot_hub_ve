import type { WidgetHandle } from "./widget/types.js";

const container = document.querySelector<HTMLElement>("[data-owner-assistant]");
const start = document.querySelector<HTMLButtonElement>("[data-owner-assistant-start]");
const error = document.querySelector<HTMLElement>("[data-owner-assistant-error]");
const csrf = document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content;
let handle: WidgetHandle | null = null;
let pageActive = true;
window.addEventListener("pagehide", () => { pageActive = false; handle?.destroy(); handle = null; }, { once: true });
window.addEventListener("pageshow", (event) => { if (event.persisted) window.location.reload(); });

async function initialize(): Promise<void> {
  if (!container || !start || !csrf || !container.dataset.previewBase) return;
  try {
    const [widget, adapters] = await Promise.all([
      import(new URL("./widget/v2/index.js", import.meta.url).href),
      import(new URL("./widget/v2/owner_transport.js", import.meta.url).href),
    ]);
    if (!pageActive) return;
    const transport = adapters.createOwnerTransport({ baseURL: container.dataset.previewBase, csrfToken: csrf });
    container.querySelector("[data-owner-assistant-js]")?.remove();
    handle = widget.mount(container, { transport, locale: "en", presentation: "embedded", title: "Store assistant", requireStart: true });
    start.disabled = container.dataset.previewReady !== "true";
    start.addEventListener("click", async () => {
      if (!handle || start.disabled || !pageActive) return;
      start.disabled = true; start.textContent = "Starting conversation…";
      await handle.startNewConversation();
      if (!pageActive) return;
      start.disabled = container.dataset.previewReady !== "true"; start.textContent = "Start new conversation";
    });
  } catch {
    if (pageActive && error) { error.textContent = "The preview could not be loaded. Refresh this page before trying again."; error.hidden = false; }
  }
}
void initialize();
