(() => {
  const root = document.getElementById("chv-widget-root");
  const script = document.currentScript;

  if (!root || !script) {
    return;
  }

  const state = {
    tenantPublicId: script.dataset.tenantPublicId || root.dataset.tenantPublicId || "",
    preview: script.dataset.preview === "true" || root.dataset.preview === "true",
    widgetToken: null,
    parentOrigin: null,
    config: null,
    sessionId: null,
    open: false,
    messages: [],
    input: "",
    status: "connecting",
    statusText: "Conectando...",
    streaming: false,
    abortController: null
  };

  const apiUrl = (path) => `${window.location.origin}${path}`;

  const storageKey = () => {
    const origin = state.parentOrigin || "preview";
    return `chv:session:${state.tenantPublicId}:${origin}`;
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
    span.textContent = value || "";
    return span.innerHTML;
  };

  const renderLauncher = () => {
    const label = state.config?.launcher_label || "Chatea con nosotros";
    const primary = state.config?.primary_color || "#D95A1B";

    return `
      <button class="chv-launcher" type="button" style="--chv-primary:${safeText(primary)}" aria-label="${safeText(label)}" data-action="open">
        <span class="chv-launcher__mark" aria-hidden="true">
          <svg viewBox="0 0 24 24" width="22" height="22" fill="none">
            <path d="M5.5 17.5 4 21l3.8-1.2c1.1.5 2.4.7 3.7.7 5 0 9-3.4 9-7.7S16.5 5 11.5 5 2.5 8.4 2.5 12.8c0 1.8.8 3.5 2 4.7Z" stroke="currentColor" stroke-width="1.8" stroke-linejoin="round"/>
            <path d="M8 12h7M8 15h4" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"/>
          </svg>
        </span>
        <span class="chv-launcher__text">${safeText(label)}</span>
      </button>
    `;
  };

  const renderMessages = () => {
    if (state.messages.length === 0) {
      const prompts = state.config?.suggested_prompts || [];

      return `
        <div class="chv-empty">
          <p>${safeText(state.config?.welcome_message || "Hola, estoy aqui para ayudarte.")}</p>
          <div class="chv-prompts">
            ${prompts
              .map(
                (prompt) =>
                  `<button class="chv-prompt" type="button" data-prompt="${safeText(prompt)}">${safeText(prompt)}</button>`
              )
              .join("")}
          </div>
        </div>
      `;
    }

    return state.messages
      .map((message) => {
        const modifier = message.role === "user" ? "chv-message--user" : "chv-message--assistant";
        const streaming = message.streaming ? `<span class="chv-cursor" aria-hidden="true"></span>` : "";
        return `
          <div class="chv-message ${modifier}">
            <p>${safeText(message.content)}${streaming}</p>
          </div>
        `;
      })
      .join("");
  };

  const renderStatus = () => {
    if (!state.statusText) {
      return "";
    }

    return `<div class="chv-status chv-status--${safeText(state.status)}" role="status">${safeText(state.statusText)}</div>`;
  };

  const renderPanel = () => {
    const primary = state.config?.primary_color || "#D95A1B";
    const placeholder = state.config?.input_placeholder || "Escribe tu pregunta...";
    const disabled = state.streaming || state.status === "disabled";

    return `
      <section class="chv-panel" style="--chv-primary:${safeText(primary)}" aria-label="Chat de soporte">
        <header class="chv-panel__header">
          <div>
            <p class="chv-kicker">Asistente de tienda</p>
            <h1>${safeText(state.config?.launcher_label || "Soporte")}</h1>
          </div>
          <button class="chv-icon-button" type="button" data-action="close" aria-label="Cerrar chat">
            <span aria-hidden="true">×</span>
          </button>
        </header>
        <div class="chv-thread" id="chv-thread" aria-live="polite">
          ${renderMessages()}
        </div>
        ${renderStatus()}
        <form class="chv-composer" data-role="composer">
          <label class="chv-sr-only" for="chv-message-input">Mensaje</label>
          <textarea id="chv-message-input" rows="1" maxlength="1200" placeholder="${safeText(placeholder)}" ${disabled ? "disabled" : ""}>${safeText(state.input)}</textarea>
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
    root.querySelector("[data-action='open']")?.addEventListener("click", openPanel);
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

  const openPanel = () => {
    state.open = true;
    render();
    window.requestAnimationFrame(() => {
      root.querySelector("#chv-message-input")?.focus();
    });
  };

  const closePanel = () => {
    state.open = false;
    render();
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

    const existing = window.localStorage.getItem(storageKey());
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
      throw publicError(data);
    }

    state.sessionId = data.session.id;
    window.localStorage.setItem(storageKey(), state.sessionId);
    return state.sessionId;
  };

  const sendMessage = async (rawContent) => {
    const content = (rawContent || "").trim();
    if (!content || state.streaming) {
      return;
    }

    state.input = "";
    state.messages.push({ role: "user", content });
    const assistant = { role: "assistant", content: "", streaming: true };
    state.messages.push(assistant);
    state.streaming = true;
    setStatus("streaming", "Escribiendo respuesta...");

    try {
      const sessionId = await ensureSession();
      await streamMessage(sessionId, content, assistant);
      assistant.streaming = false;
      state.streaming = false;
      setStatus("ready", "");
    } catch (error) {
      if (error.name === "AbortError") {
        return;
      }

      try {
        const sessionId = await ensureSession();
        const response = await syncMessage(sessionId, content);
        assistant.content = response.assistant_response?.content_redacted || fallbackText(error);
        assistant.streaming = false;
        state.streaming = false;
        setStatus("degraded", "Respondimos sin transmision en vivo.");
      } catch (fallbackError) {
        assistant.streaming = false;
        assistant.content = fallbackText(fallbackError);
        state.streaming = false;
        setStatus("error", statusText(fallbackError));
      }
    }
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

    if (event.name === "delta") {
      assistant.content += payload.delta || "";
      render();
    }

    if (event.name === "completed") {
      assistant.content =
        payload.assistant_response?.content_redacted || assistant.content || "Listo.";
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
    const error = new Error(data?.error?.message || "Assistant unavailable");
    error.code = data?.error?.code || "assistant_unavailable";
    return error;
  };

  const statusText = (error) => {
    if (error.code === "rate_limited") return "Demasiados mensajes. Intenta de nuevo en un momento.";
    if (error.code === "message_too_long") return "Ese mensaje es muy largo.";
    if (error.code === "session_expired") return "La sesion expiro. Abre una nueva conversacion.";
    if (error.code === "assistant_budget_exceeded") return "El asistente alcanzo su limite temporal.";
    return "No pudimos responder ahora. Intenta nuevamente.";
  };

  const fallbackText = (error) => {
    if (error.code === "rate_limited") return "Estoy recibiendo muchas solicitudes. Prueba otra vez en un momento.";
    return "No pude completar la respuesta ahora. Puedes intentar de nuevo con otra pregunta.";
  };

  const loadConfig = async () => {
    if (state.preview && root.dataset.previewConfig) {
      state.config = JSON.parse(root.dataset.previewConfig);
      setStatus("ready", "");
      return;
    }

    const response = await fetch(
      apiUrl(`/api/v1/widget/config?tenant_public_id=${encodeURIComponent(state.tenantPublicId)}`),
      { headers: headers() }
    );

    const data = await response.json();
    if (!response.ok) {
      throw publicError(data);
    }

    state.config = data.config;
    if (state.config.enabled === false) {
      state.status = "disabled";
      state.statusText = "";
    } else {
      state.status = "ready";
      state.statusText = "";
    }
    render();
  };

  const messageFromParent = (event) => state.parentOrigin && event.origin === state.parentOrigin;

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

    if (data.type !== "chv:init") {
      return;
    }

    if (data.tenantPublicId !== state.tenantPublicId) {
      return;
    }

    state.parentOrigin = event.origin;
    state.widgetToken = data.widgetToken || null;

    if (!state.preview && !state.widgetToken) {
      setStatus("error", "No se pudo inicializar el chat.");
      return;
    }

    try {
      await loadConfig();
    } catch (error) {
      setStatus("error", statusText(error));
    }
  });

  window.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && state.open) {
      closePanel();
    }
  });

  root.innerHTML = `<div class="chv-boot" role="status">Preparando chat...</div>`;
  window.parent.postMessage({ type: "chv:ready" }, "*");
  postResize();

  if (state.preview) {
    loadConfig().catch((error) => {
      setStatus("error", statusText(error));
    });
  }
})();
