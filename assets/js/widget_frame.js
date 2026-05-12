(() => {
  const root = document.getElementById("chv-widget-root");
  const script = document.currentScript;

  if (!root || !script) {
    return;
  }

  const DEFAULT_PRIMARY = "#0F8FA3";
  const DEFAULT_LABEL = "Asistente IA";
  const DEFAULT_WELCOME =
    "Hola, soy el asistente IA de la tienda. Puedo ayudarte a encontrar productos y resolver dudas.";
  const DEFAULT_PLACEHOLDER = "Pregunta por productos...";

  const state = {
    tenantPublicId: script.dataset.tenantPublicId || root.dataset.tenantPublicId || "",
    preview: script.dataset.preview === "true" || root.dataset.preview === "true",
    widgetToken: null,
    parentOrigin: null,
    parentUrl: "",
    pageTitle: "",
    config: null,
    sessionId: null,
    open: false,
    launcherExpanded: false,
    layout: "desktop",
    attention: false,
    messages: [],
    input: "",
    status: "connecting",
    statusText: "Conectando...",
    streaming: false,
    abortController: null,
    restorePromise: null,
    canHover: false
  };

  const apiUrl = (path) => `${window.location.origin}${path}`;
  const CONFIG_TTL_MS = 5 * 60 * 1000;
  const UI_TTL_MS = 15 * 60 * 1000;

  const storageKey = () => {
    const origin = state.parentOrigin || "preview";
    return `chv:session:${state.tenantPublicId}:${origin}`;
  };

  const configStorageKey = () => {
    const origin = state.parentOrigin || "preview";
    return `chv:config:${state.tenantPublicId}:${origin}`;
  };

  const uiStorageKey = () => {
    const origin = state.parentOrigin || "preview";
    return `chv:ui:${state.tenantPublicId}:${origin}`;
  };

  const readJson = (key) => {
    try {
      const value = window.localStorage.getItem(key);
      return value ? JSON.parse(value) : null;
    } catch (_error) {
      return null;
    }
  };

  const writeJson = (key, value) => {
    try {
      window.localStorage.setItem(key, JSON.stringify(value));
    } catch (_error) {
      // Storage can be unavailable in strict privacy modes.
    }
  };

  const removeStorage = (key) => {
    try {
      window.localStorage.removeItem(key);
    } catch (_error) {
      // Storage can be unavailable in strict privacy modes.
    }
  };

  const layoutFromViewport = (viewport) => {
    const width = Number(viewport?.width || window.innerWidth || document.documentElement.clientWidth || 1024);
    if (width <= 520) return "phone";
    if (width <= 900) return "tablet";
    return "desktop";
  };

  const canHoverFromViewport = (viewport) => {
    if (typeof viewport?.canHover === "boolean") {
      return viewport.canHover;
    }

    return window.matchMedia?.("(hover: hover) and (pointer: fine)")?.matches === true;
  };

  const applyViewport = (viewport) => {
    const previousLayout = state.layout;
    const previousCanHover = state.canHover;

    state.layout = layoutFromViewport(viewport);
    state.canHover = canHoverFromViewport(viewport);

    if (state.layout === "phone") {
      state.launcherExpanded = false;
    }

    if (!canUseLauncherExpansion()) {
      state.launcherExpanded = false;
    }

    root.dataset.layout = state.layout;
    root.dataset.canHover = state.canHover ? "true" : "false";

    return previousLayout !== state.layout || previousCanHover !== state.canHover;
  };

  const headers = () => ({
    "authorization": `Bearer ${state.widgetToken}`,
    "content-type": "application/json",
    "x-widget-parent-origin": state.parentOrigin
  });

  const postResize = () => {
    window.parent.postMessage(
      {
        type: "chv:resize",
        open: state.open,
        mode: state.open ? "open" : state.launcherExpanded ? "expanded" : "compact",
        layout: state.layout,
        position: state.config?.position || "bottom_right",
        zIndex: 2147483000
      },
      "*"
    );
  };

  const setStatus = (status, text) => {
    state.status = status;
    state.statusText = text || "";
    render();
  };

  const safeText = (value) => {
    const span = document.createElement("span");
    span.textContent = value == null ? "" : String(value);
    return span.innerHTML;
  };

  const safeUrl = (value) => {
    if (!value || typeof value !== "string") {
      return null;
    }

    try {
      const url = new URL(value);
      return ["http:", "https:"].includes(url.protocol) ? url.href : null;
    } catch (_error) {
      return null;
    }
  };

  const primaryColor = () => state.config?.primary_color || DEFAULT_PRIMARY;
  const launcherLabel = () => state.config?.launcher_label || DEFAULT_LABEL;
  const welcomeMessage = () => state.config?.welcome_message || DEFAULT_WELCOME;
  const inputPlaceholder = () => state.config?.input_placeholder || DEFAULT_PLACEHOLDER;
  const assistantKicker = () =>
    launcherLabel().trim().toLowerCase() === DEFAULT_LABEL.toLowerCase()
      ? "Asistente de tienda"
      : DEFAULT_LABEL;

  const assistantStatus = () => {
    if (state.status === "streaming") return "Escribiendo";
    if (state.status === "searching") return "Buscando";
    if (state.status === "degraded") return "Modo seguro";
    if (state.status === "error") return "No disponible";
    if (state.status === "cancelled") return "Detenido";
    if (state.status === "connecting") return "Conectando";
    return "En linea";
  };

  const renderSparkles = () => `
    <svg viewBox="0 0 24 24" width="22" height="22" fill="none" aria-hidden="true">
      <path d="M12 3.8 13.4 8l4.2 1.4-4.2 1.4L12 15l-1.4-4.2L6.4 9.4 10.6 8 12 3.8Z" fill="currentColor"/>
      <path d="m18.2 13.8.8 2.2 2.2.8-2.2.8-.8 2.2-.8-2.2-2.2-.8 2.2-.8.8-2.2ZM5.4 13l.7 1.9 1.9.7-1.9.7-.7 1.9-.7-1.9-1.9-.7 1.9-.7.7-1.9Z" fill="currentColor" opacity=".78"/>
    </svg>
  `;

  const renderLauncher = () => {
    const label = launcherLabel();
    const expanded = state.launcherExpanded && state.layout !== "phone";
    const badge = state.attention
      ? `<span class="chv-launcher__badge" aria-label="Respuesta lista">Lista</span>`
      : "";

    return `
      <button class="chv-launcher ${expanded ? "chv-launcher--expanded" : ""}" type="button" style="--chv-primary:${safeText(primaryColor())}" aria-label="${safeText(label)} - ${safeText(assistantStatus())}" data-action="open">
        <span class="chv-launcher__mark" aria-hidden="true">${renderSparkles()}</span>
        <span class="chv-launcher__state-dot" data-state="${safeText(state.status)}" aria-hidden="true"></span>
        <span class="chv-launcher__copy">
          <span class="chv-launcher__text">${safeText(label)}</span>
          <span class="chv-launcher__meta">
            <span class="chv-launcher__dot" data-state="${safeText(state.status)}"></span>
            ${state.attention ? "Respuesta lista" : safeText(assistantStatus())}
          </span>
        </span>
        ${badge}
      </button>
    `;
  };

  const renderAvatar = () => {
    const avatarUrl = safeUrl(state.config?.avatar_url);

    if (avatarUrl) {
      return `<img class="chv-avatar__image" src="${safeText(avatarUrl)}" alt="" loading="lazy" referrerpolicy="no-referrer" />`;
    }

    return `<span class="chv-avatar__glyph">${renderSparkles()}</span>`;
  };

  const renderMessages = () => {
    if (state.messages.length === 0) {
      const prompts = state.config?.suggested_prompts || [];
      const promptMarkup = prompts.length
        ? `
          <div class="chv-prompts">
            ${prompts
              .map(
                (prompt) =>
                  `<button class="chv-prompt" type="button" data-prompt="${safeText(prompt)}">${safeText(prompt)}</button>`
              )
              .join("")}
          </div>
        `
        : "";

      return `
        <div class="chv-empty">
          <div class="chv-empty__icon">${renderSparkles()}</div>
          <p>${safeText(welcomeMessage())}</p>
          ${promptMarkup}
        </div>
      `;
    }

    return state.messages
      .map((message) => {
        const modifier = message.role === "user" ? "chv-message--user" : "chv-message--assistant";
        const streaming = message.streaming ? `<span class="chv-cursor" aria-hidden="true"></span>` : "";
        const content =
          message.content || message.streaming
            ? `<p>${safeText(message.content)}${streaming}</p>`
            : `<p>Listo.</p>`;
        const citations = message.role === "assistant" ? renderCitations(message.citations || []) : "";

        return `
          <div class="chv-message ${modifier}">
            ${content}
            ${citations}
          </div>
        `;
      })
      .join("");
  };

  const renderCitations = (citations) => {
    const items = normalizeCitations(citations);

    if (items.length === 0) {
      return "";
    }

    return `
      <div class="chv-citations" aria-label="Productos relacionados">
        ${items.map(renderCitation).join("")}
      </div>
    `;
  };

  const renderCitation = (citation) => {
    const tag = citation.url ? "a" : "span";
    const href = citation.url ? ` href="${safeText(citation.url)}" target="_blank" rel="noopener noreferrer"` : "";
    const price = citation.price ? `<span>${safeText(citation.price)}</span>` : "";
    const stock = citation.stock ? `<span>${safeText(citation.stock)}</span>` : "";
    const meta = [price, stock].filter(Boolean).join("");

    return `
      <${tag} class="chv-citation"${href}>
        <span class="chv-citation__key">${safeText(citation.key)}</span>
        <span class="chv-citation__body">
          <span class="chv-citation__title">${safeText(citation.title)}</span>
          <span class="chv-citation__meta">${meta}</span>
        </span>
      </${tag}>
    `;
  };

  const normalizeCitations = (citations) =>
    citations
      .filter((citation) => citation && citation.title)
      .slice(0, 5)
      .map((citation, index) => {
        const currency = citation.currency ? `${citation.currency} ` : "";
        const price = citation.price ? `${currency}${citation.price}` : null;
        let stock = null;

        if (citation.purchasable === false || citation.available === false) {
          stock = "No disponible";
        } else if (citation.in_stock === true) {
          stock = "En stock";
        } else if (citation.in_stock === false) {
          stock = "Sin stock";
        }

        return {
          key: citation.key || `P${index + 1}`,
          title: citation.title,
          url: safeUrl(citation.url),
          price,
          stock
        };
      });

  const citationsFromPayload = (payload) => {
    const grounding = payload?.grounding || payload?.assistant_response?.metadata?.grounding || {};
    return Array.isArray(grounding.citations) ? grounding.citations : [];
  };

  const renderStatus = () => {
    if (!state.statusText) {
      return "";
    }

    return `<div class="chv-status chv-status--${safeText(state.status)}" role="status">${safeText(state.statusText)}</div>`;
  };

  const renderPanel = () => {
    const disabled = state.streaming || state.status === "disabled";

    return `
      <section class="chv-panel" style="--chv-primary:${safeText(primaryColor())}" aria-label="Chat de soporte">
        <header class="chv-panel__header">
          <div class="chv-avatar" aria-hidden="true">${renderAvatar()}</div>
          <div class="chv-panel__title">
            <p class="chv-kicker">${safeText(assistantKicker())}</p>
            <h1>${safeText(launcherLabel())}</h1>
          </div>
          <span class="chv-live-pill" data-state="${safeText(state.status)}">${safeText(assistantStatus())}</span>
          <button class="chv-icon-button" type="button" data-action="close" aria-label="Cerrar chat">
            <span aria-hidden="true">x</span>
          </button>
        </header>
        <div class="chv-thread" id="chv-thread" aria-live="polite">
          ${renderMessages()}
        </div>
        ${renderStatus()}
        <form class="chv-composer" data-role="composer">
          <label class="chv-sr-only" for="chv-message-input">Mensaje</label>
          <textarea id="chv-message-input" rows="1" maxlength="1200" placeholder="${safeText(inputPlaceholder())}" ${disabled ? "disabled" : ""}>${safeText(state.input)}</textarea>
          ${
            state.streaming
              ? `<button class="chv-send chv-send--secondary" type="button" data-action="cancel">Detener</button>`
              : `<button class="chv-send" type="submit" ${disabled ? "disabled" : ""}>Enviar</button>`
          }
        </form>
      </section>
    `;
  };

  const render = () => {
    root.dataset.layout = state.layout;
    root.dataset.open = state.open ? "true" : "false";
    root.dataset.canHover = state.canHover ? "true" : "false";

    if (state.status === "disabled") {
      root.innerHTML = "";
      postResize();
      return;
    }

    root.innerHTML = state.open ? renderPanel() : renderLauncher();
    bindEvents();
    postResize();

    const thread = document.getElementById("chv-thread");
    if (thread) {
      thread.scrollTop = thread.scrollHeight;
    }
  };

  const bindEvents = () => {
    const launcher = root.querySelector("[data-action='open']");
    launcher?.addEventListener("click", openPanel);
    launcher?.addEventListener("pointerenter", (event) => {
      if (event.pointerType === "mouse") {
        setLauncherExpanded(true);
      }
    });
    launcher?.addEventListener("pointerleave", (event) => {
      if (event.pointerType === "mouse") {
        setLauncherExpanded(false);
      }
    });
    launcher?.addEventListener("focus", () => setLauncherExpanded(true));
    launcher?.addEventListener("blur", () => setLauncherExpanded(false));
    root.querySelector("[data-action='close']")?.addEventListener("click", closePanel);
    root.querySelector("[data-action='cancel']")?.addEventListener("click", cancelStream);

    root.querySelectorAll("[data-prompt]").forEach((button) => {
      button.addEventListener("click", () => {
        sendMessage(button.dataset.prompt || "");
      });
    });

    const form = root.querySelector("[data-role='composer']");
    const input = root.querySelector("#chv-message-input");

    input?.addEventListener("input", (event) => {
      state.input = event.target.value;
    });

    input?.addEventListener("keydown", (event) => {
      if (event.key === "Enter" && !event.shiftKey) {
        event.preventDefault();
        form?.requestSubmit();
      }
    });

    form?.addEventListener("submit", (event) => {
      event.preventDefault();
      sendMessage(input?.value || "");
    });
  };

  const canUseLauncherExpansion = () => state.layout === "desktop" && state.canHover;

  const shouldAutoFocusComposer = () => state.layout === "desktop" && state.canHover;

  const setLauncherExpanded = (expanded) => {
    const next = expanded && canUseLauncherExpansion();
    if (state.open || state.launcherExpanded === next) {
      return;
    }

    state.launcherExpanded = next;
    render();
  };

  const loadUiState = () => {
    const stored = readJson(uiStorageKey());
    if (!stored || Date.now() - Number(stored.ts || 0) > UI_TTL_MS) {
      return;
    }

    state.open = stored.open === true;
  };

  const saveUiState = () => {
    writeJson(uiStorageKey(), { open: state.open, ts: Date.now() });
  };

  const openPanel = () => {
    state.open = true;
    state.launcherExpanded = false;
    state.attention = false;
    saveUiState();
    if (state.status === "ready") {
      state.statusText = "";
    }
    render();
    if (shouldAutoFocusComposer()) {
      window.requestAnimationFrame(() => {
        root.querySelector("#chv-message-input")?.focus();
      });
    }
  };

  const closePanel = () => {
    state.open = false;
    state.launcherExpanded = false;
    saveUiState();
    root.dataset.open = "false";
    root.innerHTML = "";
    postResize();
    window.requestAnimationFrame(render);
  };

  const cancelStream = () => {
    if (state.abortController) {
      state.abortController.abort();
      state.abortController = null;
      state.streaming = false;
      const current = [...state.messages].reverse().find((message) => message.streaming);
      if (current) {
        current.streaming = false;
        current.content = current.content || "Respuesta detenida.";
      }
      setStatus("cancelled", "Respuesta detenida.");
    }
  };

  const ensureSession = async () => {
    if (state.sessionId) {
      return state.sessionId;
    }

    const existing = readStoredText(storageKey());
    const payload = {
      tenant_public_id: state.tenantPublicId,
      session_id: existing || undefined,
      metadata: { locale: state.config?.locale || "es-VE" }
    };

    const response = await fetch(apiUrl("/api/v1/widget/sessions"), {
      method: "POST",
      headers: headers(),
      body: JSON.stringify(payload)
    });

    const data = await response.json();
    if (!response.ok) {
      const error = publicError(data);
      if (existing && ["not_found", "session_expired", "session_closed"].includes(error.code)) {
        removeStorage(storageKey());
        return ensureSession();
      }
      throw error;
    }

    state.sessionId = data.session.id;
    writeStoredText(storageKey(), state.sessionId);
    hydrateMessages(data.messages || []);
    return state.sessionId;
  };

  const restoreSession = async () => {
    if (state.preview || state.sessionId || !state.widgetToken) {
      return;
    }

    const existing = readStoredText(storageKey());
    if (!existing) {
      return;
    }

    if (state.restorePromise) {
      return state.restorePromise;
    }

    state.restorePromise = (async () => {
      const response = await fetch(
        apiUrl(
          `/api/v1/widget/sessions/${encodeURIComponent(existing)}?tenant_public_id=${encodeURIComponent(state.tenantPublicId)}`
        ),
        { headers: headers() }
      );

      const data = await response.json();
      if (!response.ok) {
        const error = publicError(data);
        if (["not_found", "session_expired", "session_closed"].includes(error.code)) {
          removeStorage(storageKey());
          return;
        }
        throw error;
      }

      state.sessionId = data.session.id;
      hydrateMessages(data.messages || []);
      render();
    })();

    try {
      await state.restorePromise;
    } finally {
      state.restorePromise = null;
    }
  };

  const readStoredText = (key) => {
    try {
      return window.localStorage.getItem(key);
    } catch (_error) {
      return null;
    }
  };

  const writeStoredText = (key, value) => {
    try {
      window.localStorage.setItem(key, value);
    } catch (_error) {
      // Storage can be unavailable in strict privacy modes.
    }
  };

  const hydrateMessages = (messages) => {
    if (state.messages.length > 0 || !Array.isArray(messages) || messages.length === 0) {
      return;
    }

    state.messages = messages
      .filter((message) => message && ["user", "assistant"].includes(message.role))
      .map((message) => ({
        role: message.role,
        content: message.content_redacted || "",
        citations: message.role === "assistant" ? citationsFromPayload({ assistant_response: message }) : [],
        streaming: false
      }));
  };

  const sendMessage = async (rawContent) => {
    const content = (rawContent || "").trim();
    if (!content || state.streaming) {
      return;
    }

    state.input = "";
    if (state.preview && !state.widgetToken) {
      state.messages.push({ role: "user", content });
      state.messages.push({
        role: "assistant",
        content:
          "Vista previa: instala un widget token para probar respuestas reales desde la tienda.",
        citations: [],
        streaming: false
      });
      markAssistantReady("");
      return;
    }

    try {
      await restoreSession();
    } catch (_error) {
      // A restore miss should not block a new customer message.
    }

    state.messages.push({ role: "user", content });
    const assistant = { role: "assistant", content: "", citations: [], streaming: true };
    state.messages.push(assistant);
    state.streaming = true;
    setStatus("searching", "Buscando productos y contexto de tienda...");

    try {
      const sessionId = await ensureSession();
      await streamMessage(sessionId, content, assistant);
      assistant.streaming = false;
      markAssistantReady("");
    } catch (error) {
      if (error.name === "AbortError") {
        return;
      }

      try {
        const sessionId = await ensureSession();
        const response = await syncMessage(sessionId, content);
        assistant.content = response.assistant_response?.content_redacted || fallbackText(error);
        assistant.citations = citationsFromPayload(response);
        assistant.streaming = false;
        state.streaming = false;
        if (!state.open) {
          state.attention = true;
        }
        setStatus("degraded", "Respondimos sin transmision en vivo.");
      } catch (fallbackError) {
        assistant.streaming = false;
        assistant.content = fallbackText(fallbackError);
        assistant.citations = [];
        state.streaming = false;
        setStatus("error", statusText(fallbackError));
      }
    }
  };

  const markAssistantReady = (text) => {
    state.streaming = false;
    state.abortController = null;
    if (!state.open) {
      state.attention = true;
    }
    setStatus("ready", text || "");
  };

  const streamMessage = async (sessionId, content, assistant) => {
    state.abortController = new AbortController();

    const response = await fetch(apiUrl(`/api/v1/widget/sessions/${encodeURIComponent(sessionId)}/messages/stream`), {
      method: "POST",
      headers: headers(),
      body: JSON.stringify({
        tenant_public_id: state.tenantPublicId,
        message: content,
        metadata: { locale: state.config?.locale || "es-VE" }
      }),
      signal: state.abortController.signal
    });

    if (!response.ok || !response.body) {
      throw publicError(await response.json().catch(() => null));
    }

    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let buffer = "";

    while (true) {
      const { done, value } = await reader.read();
      if (done) {
        break;
      }

      buffer += decoder.decode(value, { stream: true });
      const events = buffer.split("\n\n");
      buffer = events.pop() || "";

      for (const eventText of events) {
        handleSseEvent(eventText, assistant);
      }
    }
  };

  const handleSseEvent = (eventText, assistant) => {
    const event = {};

    eventText.split("\n").forEach((line) => {
      if (line.startsWith("event:")) {
        event.name = line.slice(6).trim();
      }

      if (line.startsWith("data:")) {
        event.data = line.slice(5).trim();
      }
    });

    const payload = event.data ? JSON.parse(event.data) : {};

    if (event.name === "message_started") {
      setStatus("streaming", "Generando respuesta...");
    }

    if (event.name === "tool_call") {
      setStatus("searching", "Consultando datos relevantes...");
    }

    if (event.name === "delta") {
      assistant.content += payload.delta || "";
      render();
    }

    if (event.name === "completed") {
      assistant.content =
        payload.assistant_response?.content_redacted || assistant.content || "Listo.";
      assistant.citations = citationsFromPayload(payload);
      assistant.streaming = false;
      render();
    }

    if (event.name === "error") {
      throw publicError(payload);
    }
  };

  const syncMessage = async (sessionId, content) => {
    const response = await fetch(apiUrl(`/api/v1/widget/sessions/${encodeURIComponent(sessionId)}/messages`), {
      method: "POST",
      headers: headers(),
      body: JSON.stringify({
        tenant_public_id: state.tenantPublicId,
        message: content,
        metadata: { locale: state.config?.locale || "es-VE" }
      })
    });

    const data = await response.json();
    if (!response.ok) {
      throw publicError(data);
    }
    return data;
  };

  const publicError = (data) => {
    const source = data?.error || data || {};
    const error = new Error(source.message || "Assistant unavailable");
    error.code = source.code || "assistant_unavailable";
    return error;
  };

  const statusText = (error) => {
    if (error.code === "rate_limited" || error.code === "assistant_rate_limited") {
      return "Demasiados mensajes. Intenta de nuevo en un momento.";
    }
    if (error.code === "message_too_long") return "Ese mensaje es muy largo.";
    if (error.code === "session_expired") return "La sesion expiro. Abre una nueva conversacion.";
    if (error.code === "assistant_budget_exceeded") return "El asistente alcanzo su limite temporal.";
    return "No pudimos responder ahora. Intenta nuevamente.";
  };

  const fallbackText = (error) => {
    if (error.code === "rate_limited" || error.code === "assistant_rate_limited") {
      return "Estoy recibiendo muchas solicitudes. Prueba otra vez en un momento.";
    }
    return "No pude completar la respuesta ahora. Puedes intentar de nuevo con otra pregunta.";
  };

  const loadConfig = async () => {
    if (state.preview && root.dataset.previewConfig) {
      state.config = JSON.parse(root.dataset.previewConfig);
      setStatus("ready", "");
      return;
    }

    const cached = readCachedConfig();
    if (cached) {
      applyConfig(cached);
    }

    const response = await fetch(
      apiUrl(`/api/v1/widget/config?tenant_public_id=${encodeURIComponent(state.tenantPublicId)}`),
      { headers: headers() }
    );

    const data = await response.json();
    if (!response.ok) {
      throw publicError(data);
    }

    writeJson(configStorageKey(), { config: data.config, ts: Date.now() });
    applyConfig(data.config);
  };

  const readCachedConfig = () => {
    const cached = readJson(configStorageKey());
    if (!cached || !cached.config || Date.now() - Number(cached.ts || 0) > CONFIG_TTL_MS) {
      return null;
    }

    return cached.config;
  };

  const applyConfig = (config) => {
    state.config = config;
    if (config.enabled === false) {
      state.status = "disabled";
      state.statusText = "";
    } else {
      state.status = "ready";
      state.statusText = "";
    }
    render();
  };

  const messageFromParent = (event) => state.parentOrigin && event.origin === state.parentOrigin;

  const applyPageContext = (data) => {
    state.parentUrl = data.parentUrl || state.parentUrl;
    state.pageTitle = data.pageTitle || state.pageTitle;
    if (data.parentViewport) {
      applyViewport(data.parentViewport);
    }
  };

  const refreshFromParentPage = async (data) => {
    applyPageContext(data);

    if (state.preview || !state.widgetToken) {
      render();
      return;
    }

    try {
      await loadConfig();
      await restoreSession();
    } catch (error) {
      setStatus("error", statusText(error));
    }
  };

  window.addEventListener("message", async (event) => {
    const data = event.data || {};

    if (data.type === "chv:open") {
      if (messageFromParent(event)) {
        openPanel();
      }
      return;
    }

    if (data.type === "chv:close") {
      if (messageFromParent(event)) {
        closePanel();
      }
      return;
    }

    if (data.type === "chv:viewport") {
      if (messageFromParent(event)) {
        const changed = applyViewport(data.viewport);
        if (changed) {
          render();
        }
      }
      return;
    }

    if (data.type === "chv:page") {
      if (messageFromParent(event)) {
        await refreshFromParentPage(data);
      }
      return;
    }

    if (data.type !== "chv:init") {
      return;
    }

    if (data.tenantPublicId !== state.tenantPublicId) {
      return;
    }

    state.parentOrigin = event.origin;
    state.widgetToken = data.widgetToken || null;
    applyPageContext(data);
    loadUiState();

    if (!state.preview && !state.widgetToken) {
      setStatus("error", "No se pudo inicializar el chat.");
      return;
    }

    try {
      await loadConfig();
      await restoreSession();
    } catch (error) {
      setStatus("error", statusText(error));
    }
  });

  window.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && state.open) {
      closePanel();
    }
  });

  root.dataset.open = "false";
  applyViewport();
  root.innerHTML = `<div class="chv-boot" role="status" aria-label="Preparando chat">${renderSparkles()}</div>`;
  window.parent.postMessage({ type: "chv:ready" }, "*");
  postResize();

  if (state.preview) {
    loadConfig().catch((error) => {
      setStatus("error", statusText(error));
    });
  }
})();
