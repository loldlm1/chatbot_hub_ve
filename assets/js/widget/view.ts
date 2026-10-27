import type { Copy } from "./locales.js";
import type { Citation, DisplayMessage, Presentation, WidgetState } from "./types.js";
import { active, liveTurn } from "./state.js";

function element<K extends keyof HTMLElementTagNameMap>(tag: K, className = "", text = ""): HTMLElementTagNameMap[K] {
  const result = document.createElement(tag); result.className = className; result.textContent = text; return result;
}
function icon(name: "chat" | "close" | "send" | "arrow"): SVGSVGElement {
  const svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  svg.setAttribute("viewBox", "0 0 24 24"); svg.setAttribute("fill", "none"); svg.setAttribute("stroke", "currentColor"); svg.setAttribute("stroke-width", "1.75"); svg.setAttribute("stroke-linecap", "round"); svg.setAttribute("stroke-linejoin", "round"); svg.setAttribute("aria-hidden", "true");
  const path = document.createElementNS(svg.namespaceURI, "path");
  path.setAttribute("d", { chat: "M5 4h14a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2h-9l-6 4v-4a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2Z M7 9h10 M7 13h6", close: "m6 6 12 12M18 6 6 18", send: "m12 19 0-14m-6 6 6-6 6 6", arrow: "M12 5v14m-6-6 6 6 6-6" }[name]); svg.append(path); return svg;
}
function safeURL(value: unknown): string | null {
  if (typeof value !== "string" || value.length > 1024) return null;
  try { const url = new URL(value); return ["http:", "https:"].includes(url.protocol) && !url.username && !url.password ? url.href : null; } catch { return null; }
}
function fact(value: unknown): string | null { return typeof value === "string" && value.length <= 256 ? value : typeof value === "number" && Number.isSafeInteger(value) ? String(value) : null; }
function money(value: unknown): string | null {
  const text = fact(value);
  return text !== null && /^-?[0-9]+(?:\.[0-9]+)?$/.test(text) ? text : null;
}
function card(value: Citation, c: Copy): HTMLElement {
  const item = element("article", "widget-product"); item.dataset.productCard = "";
  const title = fact(value.title) || fact(value.sku) || c.viewProduct;
  const url = safeURL(value.url);
  const image = safeURL(value.image_url);
  if (image) { const img = element("img", "widget-product__image"); img.src = image; img.alt = ""; img.loading = "lazy"; img.referrerPolicy = "no-referrer"; item.append(img); }
  const details = element("div", "widget-product__body");
  const heading = element("h3", "widget-product__title");
  if (url) { const link = element("a", "", title); link.href = url; link.target = "_blank"; link.rel = "noopener noreferrer"; link.referrerPolicy = "no-referrer"; heading.append(link); } else heading.textContent = title;
  details.append(heading);
  const amount = money(value.price);
  const currency = fact(value.currency);
  details.append(element("p", "widget-product__price", amount === null ? c.priceUnavailable : currency ? `${currency} ${amount}` : `${amount} · ${c.currencyUnknown}`));
  const rows: string[] = [];
  if (typeof value.in_stock === "boolean") rows.push(value.in_stock ? c.inStock : c.outOfStock);
  if (typeof value.available === "boolean") rows.push(value.available ? c.availableProduct : c.unavailableProduct);
  if (value.purchasable === false) rows.push(c.notPurchasable);
  const quantity = fact(value.available_quantity); if (quantity !== null) rows.push(`${c.quantity}: ${quantity}`);
  if (rows.length) details.append(element("p", "widget-product__facts", rows.join(" · ")));
  for (const [field, unit] of [["price_ves", "VES"], ["price_usd", "USD"]] as const) {
    const amount = money(value[field]); if (amount !== null) details.append(element("p", "widget-product__facts", `${unit} ${amount}`));
  }
  const reference = money(value.reference_price); if (reference !== null) details.append(element("p", "widget-product__facts", `${c.reference}: ${fact(value.reference_currency) || c.currencyUnknown} ${reference}`));
  item.append(details); return item;
}
export interface ViewActions { send(input: string): void; stop(): void; newConversation(): void; reconcile(): void; retry(): void; resume(): void; close(): void }

export function createView(host: HTMLElement, root: ShadowRoot, c: Copy, title: string, presentation: Presentation, requireStart: boolean, actions: ViewActions) {
  const stylesheet = element("link"); stylesheet.rel = "stylesheet"; stylesheet.crossOrigin = "anonymous"; stylesheet.href = new URL("./widget.css", import.meta.url).href;
  const launcher = element("button", "widget-launcher"); launcher.type = "button"; launcher.setAttribute("aria-label", c.open); launcher.setAttribute("aria-expanded", "false"); launcher.append(icon("chat"), element("span", "", c.title));
  const panel = element("dialog", "widget-panel"); panel.setAttribute("aria-label", title); panel.setAttribute("aria-modal", "false"); panel.hidden = true;
  const header = element("header", "widget-header");
  const identity = element("div", "widget-header__identity"); const mark = element("span", "widget-mark"); mark.append(icon("chat"));
  const heading = element("h2", "widget-title", title); heading.tabIndex = -1;
  identity.append(mark, heading);
  const close = element("button", "widget-icon-button"); close.type = "button"; close.setAttribute("aria-label", c.close); close.append(icon("close"));
  header.append(identity); if (presentation === "floating") header.append(close);
  const transcript = element("div", "widget-transcript"); transcript.setAttribute("role", "region"); transcript.setAttribute("aria-label", title); transcript.tabIndex = 0;
  const welcome = element("div", "widget-welcome"); welcome.append(element("h3", "", c.welcome), element("p", "", requireStart ? c.startFirst : c.introduction));
  const suggestions = element("div", "widget-suggestions");
  const suggestionButtons = [c.suggestionOne, c.suggestionTwo].map((text) => {
    const button = element("button", "widget-suggestion", text); button.type = "button"; suggestions.append(button); return button;
  });
  welcome.append(suggestions);
  const messages = element("div", "widget-messages"); transcript.append(welcome, messages);
  const latest = element("button", "widget-latest", c.newResponse); latest.type = "button"; latest.hidden = true;
  const status = element("p", "widget-status", c.idle); status.setAttribute("role", "status"); status.setAttribute("aria-live", "polite"); status.setAttribute("aria-atomic", "true");
  const problem = element("p", "widget-problem"); problem.hidden = true;
  const controls = element("div", "widget-recovery");
  const reconcile = element("button", "widget-button widget-button--secondary", c.reconcile); reconcile.type = "button";
  const retry = element("button", "widget-button widget-button--secondary", c.retry); retry.type = "button";
  const resume = element("button", "widget-button widget-button--secondary", c.resume); resume.type = "button";
  const fresh = element("button", "widget-button widget-button--secondary", c.newConversation); fresh.type = "button";
  controls.append(reconcile, retry, resume, fresh);
  const composer = element("form", "widget-composer");
  const label = element("label", "widget-sr-only", c.message); label.htmlFor = "widget-message";
  const input = element("textarea", "widget-input"); input.id = "widget-message"; input.name = "message"; input.rows = 2; input.maxLength = 3000; input.placeholder = c.placeholder; input.setAttribute("autocomplete", "off"); input.setAttribute("aria-describedby", "widget-input-error");
  const validation = element("p", "widget-input-error"); validation.id = "widget-input-error"; validation.setAttribute("role", "alert"); validation.hidden = true;
  for (const button of suggestionButtons) button.addEventListener("click", () => { input.value = button.textContent || ""; input.focus(); });
  const send = element("button", "widget-button widget-send", c.send); send.type = "submit"; send.append(icon("send"));
  const stop = element("button", "widget-button widget-button--secondary", c.stop); stop.type = "button"; stop.hidden = true;
  const footer = element("div", "widget-composer__footer"); footer.append(element("span", "widget-keyboard-hint", c.keyboard), stop, send);
  composer.append(label, input, validation, footer);
  const privacy = element("p", "widget-privacy", c.privacy);
  panel.append(header, transcript, latest, status, problem, controls, composer, privacy);
  root.append(stylesheet, launcher, panel);
  let opened = false, pinned = true, modal = false;
  let previousFocus: HTMLElement | null = null;
  let renderKeys = "";
  const nodes = new Map<string, { section: HTMLElement; text: HTMLElement; products: HTMLElement; cards: Citation[] }>();
  const narrow = window.matchMedia("(max-width: 600px)");
  const scrollBottom = () => { transcript.scrollTop = welcome.hidden ? transcript.scrollHeight : 0; pinned = true; latest.hidden = true; };
  const scrolled = () => { pinned = transcript.scrollHeight - transcript.scrollTop - transcript.clientHeight < 64; if (pinned) latest.hidden = true; };
  const transcriptSize = new ResizeObserver(() => { if (opened && pinned) scrollBottom(); });
  transcriptSize.observe(transcript);
  transcript.addEventListener("scroll", scrolled, { passive: true }); latest.addEventListener("click", scrollBottom);
  const listen = (node: HTMLElement, callback: () => void) => node.addEventListener("click", callback);
  listen(close, actions.close); listen(reconcile, actions.reconcile); listen(retry, actions.retry); listen(resume, actions.resume); listen(fresh, actions.newConversation); listen(stop, actions.stop);
  const submit = () => {
    const text = input.value.trim();
    if (!text || Array.from(text).length > 1500 || new TextEncoder().encode(text).length > 8000) {
      validation.textContent = c.tooLong; validation.hidden = false; input.setAttribute("aria-invalid", "true"); input.focus(); return;
    }
    validation.hidden = true; input.removeAttribute("aria-invalid"); actions.send(text);
  };
  composer.addEventListener("submit", (event) => { event.preventDefault(); if (!send.disabled) submit(); });
  input.addEventListener("keydown", (event) => { if (event.key === "Enter" && !event.shiftKey && !event.isComposing) { event.preventDefault(); if (!send.disabled) submit(); } });
  panel.addEventListener("cancel", (event) => { event.preventDefault(); actions.close(); });
  panel.addEventListener("keydown", (event) => {
    if (event.key === "Tab" && modal) {
      const focusable = Array.from(panel.querySelectorAll<HTMLElement>("button, a[href], textarea, input, select, [tabindex]"))
        .filter((node) => node.tabIndex >= 0 && !node.matches(":disabled") && node.getClientRects().length > 0);
      const first = focusable[0], last = focusable[focusable.length - 1];
      if (event.shiftKey && (root.activeElement === first || !focusable.includes(root.activeElement as HTMLElement))) {
        event.preventDefault(); last?.focus();
      } else if (!event.shiftKey && root.activeElement === last) {
        event.preventDefault(); first?.focus();
      }
    }
    if (event.key === "Escape" && !modal && presentation === "floating") { event.preventDefault(); actions.close(); }
  });
  function showMode() {
    if (!opened) return;
    const nextModal = presentation === "floating" && narrow.matches;
    if (panel.open && nextModal !== modal) panel.close();
    modal = nextModal;
    panel.setAttribute("aria-modal", String(modal));
    if (!panel.open) { if (modal) panel.showModal(); else panel.show(); }
    host.dataset.modal = String(modal);
  }
  narrow.addEventListener("change", showMode);
  return {
    launcher,
    open() {
      if (opened || host.hidden) return;
      opened = true;
      const focused = root.activeElement || document.activeElement;
      previousFocus = focused instanceof HTMLElement && focused !== host ? focused : null;
      panel.hidden = false; launcher.setAttribute("aria-expanded", "true"); showMode();
      if (presentation === "floating") heading.focus({ preventScroll: true });
      if (pinned) scrollBottom();
    },
    close(restore = true) {
      if (!opened) return;
      opened = false; panel.close(); panel.hidden = true; launcher.setAttribute("aria-expanded", "false");
      if (restore && presentation === "floating") (previousFocus?.isConnected && previousFocus !== document.body ? previousFocus : launcher).focus({ preventScroll: true });
    },
    clearInput() { input.value = ""; input.scrollTop = 0; },
    render(state: WidgetState) {
      const phaseText = c[state.phase];
      const statusText = state.tool ? c[state.tool] : phaseText;
      if (status.textContent !== statusText) status.textContent = statusText;
      const message = state.problem === "uncertain" ? c.uncertainProblem : state.problem ? c[state.problem] : "";
      problem.textContent = message; problem.hidden = !message;
      const busy = active(state);
      input.disabled = ["creating", "submitting", "uncertain", "blocked"].includes(state.phase) || (requireStart && !state.conversation);
      for (const button of suggestionButtons) button.disabled = input.disabled;
      send.disabled = input.disabled || busy || liveTurn(state); stop.hidden = !liveTurn(state) || ["uncertain", "submitting", "blocked"].includes(state.phase);
      reconcile.hidden = state.phase !== "uncertain";
      retry.hidden = !state.canRetry || busy || state.phase === "blocked";
      resume.hidden = !liveTurn(state) || !["failed"].includes(state.phase);
      fresh.hidden = !["blocked", "failed", "uncertain", "cancelled", "completed"].includes(state.phase);
      controls.hidden = [reconcile, retry, resume, fresh].every((button) => button.hidden);
      welcome.hidden = state.messages.length > 0;
      const keys = state.messages.map((message) => message.id).join("|");
      let changed = keys !== renderKeys;
      if (keys !== renderKeys) {
        for (const [id, node] of nodes) if (!state.messages.some((message) => message.id === id)) { node.section.remove(); nodes.delete(id); }
        renderKeys = keys;
      }
      for (const message of state.messages) {
        let node = nodes.get(message.id);
        if (!node) {
          const section = element("section", `widget-message widget-message--${message.role}`); section.dataset.messageRole = message.role;
          const who = element("h3", "widget-message__role", message.role === "user" ? c.you : c.assistant);
          const text = element("p", "widget-message__text");
          const products = element("div", "widget-products"); products.setAttribute("aria-label", c.products);
          section.append(who, text, products); messages.append(section);
          node = { section, text, products, cards: [] }; nodes.set(message.id, node);
        }
        if (node.text.textContent !== message.text) { node.text.textContent = message.text; changed = true; }
        node.text.hidden = !message.text;
        if (node.cards !== message.citations) { node.products.replaceChildren(...message.citations.slice(0, 5).map((citation) => card(citation, c))); node.cards = message.citations; changed = true; }
        node.section.hidden = !message.text && message.citations.length === 0;
      }
      if (changed) { if (pinned) scrollBottom(); else latest.hidden = false; }
    },
    destroy() { transcriptSize.disconnect(); narrow.removeEventListener("change", showMode); this.close(false); nodes.clear(); root.replaceChildren(); },
  };
}
