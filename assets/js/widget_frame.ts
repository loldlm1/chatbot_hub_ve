import {
  fallbackText,
  isRecoverableSnapshotError,
  providerRetryAvailableAt,
  publicError,
  retryCountdownLabel,
  statusText
} from "./widget_frame/errors";
import { safeText, safeUrl } from "./widget_frame/dom";
import {
  readJson,
  readStoredText,
  removeStorage,
  writeJson,
  writeStoredText
} from "./widget_frame/storage";
import {
  clearedRetryState,
  failedRetryState
} from "./widget_frame/retry_state";

(() => {
  const root = document.getElementById("aapv-widget-root");
  const script = document.currentScript as HTMLScriptElement | null;

  if (!root || !script) {
    return;
  }

  const DEFAULT_PRIMARY = "#0F8FA3";
  const DEFAULT_LABEL = "Asistente IA";
  const DEFAULT_WELCOME =
    "Hola, soy el asistente IA de la tienda. Puedo ayudarte a encontrar productos y resolver dudas.";
  const DEFAULT_PLACEHOLDER = "Pregunta por productos...";
  const DEFAULT_TOOL_ACTIVITY_TEXT = "Estoy revisando informacion disponible para responder mejor.";
  const DEFAULT_WORKFLOW_PHASE = "understanding";
  const WORKFLOW_TRAIL_LIMIT = 6;
  const WORKFLOW_LONG_WAIT_MS = 70_000;
  const WORKFLOW_DEGRADED_WAIT_MS = 100_000;
  const WORKFLOW_PROGRESS_LABELS = {
    understanding: "Entendiendo tu consulta",
    planning: "Organizando la mejor respuesta",
    capability_review: "Revisando capacidades disponibles",
    checking_catalog: "Consultando el catalogo",
    validating_options: "Validando opciones",
    validating_evidence: "Validando evidencia disponible",
    preparing_answer: "Preparando respuesta",
    cancelling: "Deteniendo respuesta",
    long_wait: "Esto esta tardando mas de lo normal",
    degraded_wait: "Seguimos trabajando; puedes detener si lo prefieres",
    recovery_check: "Revisando una ruta segura"
  };
  const WORKFLOW_PROGRESS_STATES = {
    cancelling: "waiting",
    long_wait: "waiting",
    degraded_wait: "degraded"
  };
  const PREVIEW_PRODUCT_PROMPT = "Vista previa de 3 productos";
  const PREVIEW_PRODUCT_MIN = 1;
  const PREVIEW_PRODUCT_MAX = 5;
  const SCROLL_PIN_THRESHOLD = 48;
  const COMPOSER_MIN_HEIGHT = 46;
  const COMPOSER_MAX_HEIGHT = 128;
  const messageTimeFormatter = (() => {
    try {
      return new Intl.DateTimeFormat("es-VE", { hour: "2-digit", minute: "2-digit" });
    } catch (_error) {
      return null;
    }
  })();

  const boundedPreviewProductCount = (value, fallback = 3) => {
    const parsed = Number.parseInt(value, 10);
    const count = Number.isFinite(parsed) ? parsed : fallback;
    return Math.min(PREVIEW_PRODUCT_MAX, Math.max(PREVIEW_PRODUCT_MIN, count));
  };

  const normalizeWidgetKind = (value) => (value === "organization" ? "organization" : "tenant");

  const initialOrganizationPublicId =
    script.dataset.organizationPublicId || root.dataset.organizationPublicId || "";
  const initialWidgetKind = normalizeWidgetKind(
    script.dataset.widgetKind || root.dataset.widgetKind || (initialOrganizationPublicId ? "organization" : "tenant")
  );

  const state = {
    widgetKind: initialWidgetKind,
    tenantPublicId: script.dataset.tenantPublicId || root.dataset.tenantPublicId || "",
    organizationPublicId: initialOrganizationPublicId,
    assistantPublicId: script.dataset.assistantPublicId || root.dataset.assistantPublicId || "",
    preview: script.dataset.preview === "true" || root.dataset.preview === "true",
    previewProductCount: boundedPreviewProductCount(
      script.dataset.previewProductCount || root.dataset.previewProductCount,
      3
    ),
    widgetToken: null,
    parentOrigin: null,
    parentUrl: "",
    pageTitle: "",
    config: null,
    sessionId: null,
    open: false,
    menuOpen: false,
    frameVisible: true,
    launcherExpanded: false,
    layout: "desktop",
    unreadCount: 0,
    messages: [],
    input: "",
    status: "connecting",
    statusText: "Conectando...",
    streaming: false,
    abortController: null,
    restoringSession: false,
    restorePromise: null,
    sessionRefreshPromise: null,
    sessionRefreshController: null,
    sessionRefreshGeneration: 0,
    terminalRefreshTimer: null,
    terminalRefreshAttempts: 0,
    errorRecoveryRefreshTimer: null,
    errorRecoveryRefreshAttempts: 0,
    workflowWaitTimers: {
      longWait: null,
      degradedWait: null
    },
    retryCooldownTimer: null,
    closeRenderTimer: null,
    canHover: false,
    threadPinned: true,
    showJumpToBottom: false,
    forceScrollBottom: false,
    refocusComposer: false
  };

  const apiUrl = (path) => `${window.location.origin}${path}`;
  const scopePublicId = () =>
    state.widgetKind === "organization" ? state.organizationPublicId : state.tenantPublicId;
  const scopeParamName = () =>
    state.widgetKind === "organization" ? "organization_public_id" : "tenant_public_id";
  const scopePayload = () => ({ [scopeParamName()]: scopePublicId() });
  const scopeQuery = () => `${scopeParamName()}=${encodeURIComponent(scopePublicId())}`;
  const apiBasePath = () =>
    state.widgetKind === "organization" ? "/api/v1/organization_widget" : "/api/v1/widget";
  const CONFIG_TTL_MS = 5 * 60 * 1000;
  const UI_TTL_MS = 15 * 60 * 1000;
  const CLOSE_RENDER_DELAY_MS = 220;
  const TERMINAL_REFRESH_BASE_INTERVAL_MS = 3000;
  const TERMINAL_REFRESH_MAX_INTERVAL_MS = 15000;
  const TERMINAL_REFRESH_MAX_ATTEMPTS = 20;
  const ERROR_RECOVERY_REFRESH_BASE_INTERVAL_MS = 3000;
  const ERROR_RECOVERY_REFRESH_MAX_INTERVAL_MS = 15000;
  const ERROR_RECOVERY_REFRESH_MAX_ATTEMPTS = 6;

  const storageKey = () => {
    const origin = state.parentOrigin || "preview";
    if (state.widgetKind === "tenant") {
      return `aapv:session:${state.tenantPublicId}:${origin}`;
    }

    return `aapv:session:organization:${state.organizationPublicId}:${origin}`;
  };

  const configStorageKey = () => {
    const origin = state.parentOrigin || "preview";
    if (state.widgetKind === "tenant") {
      return `aapv:config:${state.tenantPublicId}:${origin}`;
    }

    return `aapv:config:organization:${state.organizationPublicId}:${origin}`;
  };

  const uiStorageKey = () => {
    const origin = state.parentOrigin || "preview";
    if (state.widgetKind === "tenant") {
      return `aapv:ui:${state.tenantPublicId}:${origin}`;
    }

    return `aapv:ui:organization:${state.organizationPublicId}:${origin}`;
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

  const applyViewport = (viewport = null) => {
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
        type: "aapv:resize",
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

  const safeMessageBlocks = (value) => {
    const blocks = [];
    let paragraph = [];
    let list = null;

    const flushParagraph = () => {
      const text = paragraph.join(" ").replace(/\s+/g, " ").trim();
      if (text) {
        blocks.push({ type: "paragraph", text });
      }
      paragraph = [];
    };

    const flushList = () => {
      if (list?.items?.length) {
        blocks.push(list);
      }
      list = null;
    };

    String(value || "")
      .replace(/\r\n/g, "\n")
      .split("\n")
      .forEach((line) => {
        const trimmed = line.trim();

        if (!trimmed) {
          flushParagraph();
          flushList();
          return;
        }

        const ordered = trimmed.match(/^\d+[.)]\s+(.+)$/u);
        const unordered = trimmed.match(/^[-*]\s+(.+)$/u);

        if (ordered || unordered) {
          flushParagraph();

          const type = ordered ? "ol" : "ul";
          const text = ordered ? ordered[1] : unordered[1];

          if (!list || list.type !== type) {
            flushList();
            list = { type, items: [] };
          }

          list.items.push(text.trim());
          return;
        }

        flushList();
        paragraph.push(trimmed);
      });

    flushParagraph();
    flushList();

    return blocks;
  };

  const renderAssistantContent = (value, streaming, thinkingClass = "") => {
    if (thinkingClass) {
      return `<div class="aapv-message__body"><p class="aapv-message__thinking">${safeText(value)}${streaming}</p></div>`;
    }

    const renderedBlocks = safeMessageBlocks(value)
      .map((block) => {
        if (block.type === "paragraph") {
          return `<p>${safeText(block.text)}</p>`;
        }

        if (block.type === "ol" || block.type === "ul") {
          const items = block.items.map((item) => `<li>${safeText(item)}</li>`).join("");
          return `<${block.type}>${items}</${block.type}>`;
        }

        return "";
      })
      .join("");

    return `<div class="aapv-message__body">${renderedBlocks || `<p>${safeText(value)}</p>`}${streaming}</div>`;
  };

  const renderWorkflowTrail = (message) => {
    const trail = Array.isArray(message.workflowTrail) ? message.workflowTrail : [];

    if (trail.length === 0) {
      return "";
    }

    const items = trail
      .map((item) => {
        const phaseId = normalizeWorkflowPhase(item.phaseId);
        const label = WORKFLOW_PROGRESS_LABELS[phaseId];
        const state = item.state || "active";

        return `
          <li class="aapv-workflow-trail__item" data-state="${safeText(state)}">
            <span class="aapv-workflow-trail__dot" aria-hidden="true"></span>
            <span>${safeText(label)}</span>
          </li>
        `;
      })
      .join("");

    return `
      <div class="aapv-workflow-trail" role="status" aria-live="polite">
        <ol class="aapv-workflow-trail__list" aria-label="Progreso de respuesta">${items}</ol>
      </div>
    `;
  };

  const renderPendingAssistantContent = (message, streaming) => {
    const pendingText = message.pendingLabel || workflowProgressForPhase(DEFAULT_WORKFLOW_PHASE).label;

    return `
      <div class="aapv-message__body aapv-message__body--pending">
        <p class="aapv-message__thinking">${safeText(pendingText)}${streaming}</p>
        ${renderWorkflowTrail(message)}
      </div>
    `;
  };

  const renderPlainContent = (value, streaming, thinkingClass = "") => {
    const className = thinkingClass ? ` class="${thinkingClass}"` : "";
    return `<div class="aapv-message__body"><p${className}>${safeText(value)}${streaming}</p></div>`;
  };

  const nowIso = () => new Date().toISOString();

  const createClientTurnId = () => {
    if (window.crypto?.randomUUID) {
      return `widget_${window.crypto.randomUUID()}`;
    }

    const random = Math.random().toString(36).slice(2);
    return `widget_${Date.now().toString(36)}_${random}`;
  };

  const formatMessageTime = (value) => {
    if (!value) {
      return "";
    }

    const date = new Date(value);
    if (Number.isNaN(date.getTime())) {
      return "";
    }

    if (messageTimeFormatter) {
      return messageTimeFormatter.format(date);
    }

    return date.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit" });
  };

  const normalizeToolActivityText = (value) => {
    const text = String(value || "")
      .replace(/\s+/g, " ")
      .trim()
      .slice(0, 140)
      .trim();

    return text || DEFAULT_TOOL_ACTIVITY_TEXT;
  };

  const normalizeWorkflowPhase = (value, fallback = DEFAULT_WORKFLOW_PHASE) => {
    const phase = String(value || "")
      .trim()
      .toLowerCase();

    return Object.prototype.hasOwnProperty.call(WORKFLOW_PROGRESS_LABELS, phase) ? phase : fallback;
  };

  const workflowProgressForPhase = (phaseId) => {
    const normalized = normalizeWorkflowPhase(phaseId);

    return {
      phaseId: normalized,
      label: WORKFLOW_PROGRESS_LABELS[normalized],
      state: WORKFLOW_PROGRESS_STATES[normalized] || "active"
    };
  };

  const normalizeWorkflowProgress = (value, fallback = DEFAULT_WORKFLOW_PHASE) => {
    const source = value && typeof value === "object" ? value : {};
    const phaseId = normalizeWorkflowPhase(source.phase_id || source.phaseId || value, fallback);

    return workflowProgressForPhase(phaseId);
  };

  const workflowProgressFromTurn = (turn) => {
    if (!turn) {
      return null;
    }

    if (turn.cancellation_requested === true) {
      return workflowProgressForPhase("cancelling");
    }

    if (turn.workflow_progress) {
      return normalizeWorkflowProgress(turn.workflow_progress);
    }

    if (turn.public_status === "tool_running") {
      return workflowProgressForPhase("checking_catalog");
    }

    if (turn.public_status === "thinking") {
      return workflowProgressForPhase("understanding");
    }

    return null;
  };

  const workflowStatusForPhase = (phaseId) => {
    if (phaseId === "cancelling") return "cancelling";
    if (phaseId === "checking_catalog") return "searching";
    if (phaseId === "degraded_wait") return "degraded";
    return "streaming";
  };

  const setAssistantWorkflowProgress = (assistant, value, opts = { status: true }) => {
    if (!assistant || assistant.streaming === false) {
      return;
    }

    const progress = normalizeWorkflowProgress(value);
    const trail = Array.isArray(assistant.workflowTrail) ? assistant.workflowTrail : [];
    const priorTrail = trail
      .filter((item) => item?.phaseId !== progress.phaseId)
      .map((item) => ({
        ...item,
        state: item.state === "active" ? "done" : item.state
      }));

    assistant.workflowTrail = [...priorTrail, progress].slice(-WORKFLOW_TRAIL_LIMIT);
    assistant.pendingLabel = progress.label;

    if (opts.status !== false) {
      setStatus(workflowStatusForPhase(progress.phaseId), progress.label);
    } else {
      render();
    }
  };

  const elapsedSince = (startedAt) => {
    const parsed = Date.parse(startedAt || "");
    return Number.isFinite(parsed) ? Math.max(0, Date.now() - parsed) : 0;
  };

  const clearWorkflowWaitTimers = () => {
    if (state.workflowWaitTimers.longWait) {
      window.clearTimeout(state.workflowWaitTimers.longWait);
      state.workflowWaitTimers.longWait = null;
    }

    if (state.workflowWaitTimers.degradedWait) {
      window.clearTimeout(state.workflowWaitTimers.degradedWait);
      state.workflowWaitTimers.degradedWait = null;
    }
  };

  const scheduleWorkflowWaitTimers = (assistant, startedAt = null) => {
    clearWorkflowWaitTimers();

    if (!assistant || assistant.streaming === false) {
      return;
    }

    const elapsed = elapsedSince(startedAt || assistant.inserted_at);
    const longDelay = Math.max(0, WORKFLOW_LONG_WAIT_MS - elapsed);
    const degradedDelay = Math.max(0, WORKFLOW_DEGRADED_WAIT_MS - elapsed);

    state.workflowWaitTimers.longWait = window.setTimeout(() => {
      state.workflowWaitTimers.longWait = null;

      if (assistant.streaming && !assistant.content) {
        setAssistantWorkflowProgress(assistant, "long_wait");
      }
    }, longDelay);

    state.workflowWaitTimers.degradedWait = window.setTimeout(() => {
      state.workflowWaitTimers.degradedWait = null;

      if (assistant.streaming && !assistant.content) {
        setAssistantWorkflowProgress(assistant, "degraded_wait");
      }
    }, degradedDelay);
  };

  const primaryColor = () => state.config?.primary_color || DEFAULT_PRIMARY;
  const launcherLabel = () => state.config?.launcher_label || DEFAULT_LABEL;
  const welcomeMessage = () => state.config?.welcome_message || DEFAULT_WELCOME;
  const inputPlaceholder = () => state.config?.input_placeholder || DEFAULT_PLACEHOLDER;
  const previewProductPrompt = (count = state.previewProductCount) => {
    const productCount = boundedPreviewProductCount(count, 3);
    if (productCount === 3) return PREVIEW_PRODUCT_PROMPT;
    return `Vista previa de ${productCount} ${productCount === 1 ? "producto" : "productos"}`;
  };
  const assistantKicker = () =>
    launcherLabel().trim().toLowerCase() === DEFAULT_LABEL.toLowerCase()
      ? "Asistente de tienda"
      : DEFAULT_LABEL;

  const assistantStatus = () => {
    if (state.status === "streaming") return "Escribiendo";
    if (state.status === "searching") return "Buscando";
    if (state.status === "cancelling") return "Deteniendo";
    if (state.status === "degraded") return "Respuesta completa";
    if (state.status === "error") return "No disponible";
    if (state.status === "cancelled") return "Detenido";
    if (state.status === "connecting") return "Conectando";
    return "En linea";
  };

  const renderAssistantGlyph = () => `
    <svg class="aapv-assistant-glyph" viewBox="0 0 24 24" width="25" height="25" fill="none" aria-hidden="true" focusable="false">
      <g transform="translate(0.8 -0.45)">
        <path class="aapv-glyph-bubble" d="M5.3 8.1c0-2.4 1.9-4.2 4.3-4.2h5.6c2.4 0 4.3 1.8 4.3 4.2v3.3c0 2.4-1.9 4.2-4.3 4.2h-3.3l-3.3 2.8c-.5.4-1.2 0-1.2-.6v-2.6a4.2 4.2 0 0 1-2.1-3.8V8.1Z"/>
        <path class="aapv-glyph-detail" d="m12.7 6.5.7 2.1 2.1.7-2.1.7-.7 2.1-.7-2.1-2.1-.7 2.1-.7.7-2.1Z"/>
        <circle class="aapv-glyph-detail" cx="9.4" cy="12.5" r="1.05"/>
        <circle class="aapv-glyph-detail" cx="15.6" cy="12.5" r="1.05"/>
      </g>
    </svg>
  `;

  const hasUnread = () => state.unreadCount > 0;
  const unreadBadgeLabel = () => (state.unreadCount > 9 ? "9+" : String(state.unreadCount));
  const launcherMetaText = () => (hasUnread() ? "Respuesta lista" : assistantStatus());

  const renderLauncher = () => {
    const label = launcherLabel();
    const expanded = state.launcherExpanded && canUseLauncherExpansion();
    const badge = hasUnread()
      ? `<span class="aapv-launcher__badge" aria-label="${safeText(unreadBadgeLabel())} respuesta lista">${safeText(unreadBadgeLabel())}</span>`
      : "";
    const ariaStatus = hasUnread()
      ? `${unreadBadgeLabel()} respuesta lista`
      : assistantStatus();

    return `
      <button class="aapv-launcher ${expanded ? "aapv-launcher--expanded" : ""}" type="button" style="--aapv-primary:${safeText(primaryColor())}" aria-label="${safeText(label)} - ${safeText(ariaStatus)}" data-action="open">
        <span class="aapv-launcher__surface" aria-hidden="true">
          <span class="aapv-launcher__mark">${renderAssistantGlyph()}</span>
          <span class="aapv-launcher__copy">
            <span class="aapv-launcher__text">${safeText(label)}</span>
            <span class="aapv-launcher__meta">
              <span class="aapv-launcher__dot" data-state="${safeText(state.status)}"></span>
              <span class="aapv-launcher__status-text">${safeText(launcherMetaText())}</span>
            </span>
          </span>
        </span>
        <span class="aapv-launcher__state-dot" data-state="${safeText(state.status)}" aria-hidden="true"></span>
        ${badge}
      </button>
    `;
  };

  const renderAvatar = () => {
    const avatarUrl = safeUrl(state.config?.avatar_url);

    if (avatarUrl) {
      return `<img class="aapv-avatar__image" src="${safeText(avatarUrl)}" alt="" loading="lazy" referrerpolicy="no-referrer" />`;
    }

    return `<span class="aapv-avatar__glyph">${renderAssistantGlyph()}</span>`;
  };

  const renderMessages = () => {
    if (state.restoringSession && state.messages.length === 0) {
      return `
        <div class="aapv-restore" role="status" aria-live="polite">
          <span class="aapv-restore__indicator" aria-hidden="true"></span>
          <span>Cargando conversacion...</span>
        </div>
      `;
    }

    if (state.messages.length === 0) {
      const prompts = state.config?.suggested_prompts || [];
      const promptMarkup = prompts.length
        ? `
          <div class="aapv-prompts">
            ${prompts
              .map(
                (prompt) =>
                  `<button class="aapv-prompt" type="button" data-prompt="${safeText(prompt)}">${safeText(prompt)}</button>`
              )
              .join("")}
          </div>
        `
        : "";

      return `
        <div class="aapv-empty">
          <div class="aapv-empty__icon">${renderAssistantGlyph()}</div>
          <p>${safeText(welcomeMessage())}</p>
          ${promptMarkup}
        </div>
      `;
    }

    return state.messages
      .map((message) => {
        const modifier = message.role === "user" ? "aapv-message--user" : "aapv-message--assistant";
        const streaming = message.streaming ? `<span class="aapv-cursor" aria-hidden="true"></span>` : "";
        const pendingText = message.pendingLabel || "Pensando...";
        const visibleContent = message.content || (message.streaming ? pendingText : "Listo.");
        const thinkingClass = message.streaming && !message.content ? "aapv-message__thinking" : "";
        const content =
          message.role === "assistant" && message.streaming && !message.content
            ? renderPendingAssistantContent(message, streaming)
            : message.role === "assistant"
              ? renderAssistantContent(visibleContent, streaming, thinkingClass)
              : renderPlainContent(visibleContent, streaming, thinkingClass);
        const citationPresentation =
          message.role === "assistant"
            ? presentCitations(message.citations || [], message.presentation)
            : { items: [], title: "Recomendaciones" };
        const citationItems = citationPresentation.items;
        const citations = renderCitations(citationItems, citationPresentation.title);
        const productModifier = citationItems.length > 0 ? "aapv-message--has-products" : "";
        const meta = renderMessageMeta(message);
        const retry = renderMessageRetry(message);

        return `
          <div class="aapv-message ${modifier} ${productModifier}">
            ${content}
            ${citations}
            ${retry}
            ${meta}
          </div>
        `;
      })
      .join("");
  };

  const renderMessageMeta = (message) => {
    const rawTimestamp = message.inserted_at || message.timestamp;
    const formatted = formatMessageTime(rawTimestamp);

    if (!formatted) {
      return "";
    }

    return `<div class="aapv-message__meta"><time datetime="${safeText(rawTimestamp)}">${safeText(formatted)}</time></div>`;
  };

  const renderMessageRetry = (message) => {
    if (message.role !== "assistant" || !message.retryable || !message.turnId || state.streaming) {
      return "";
    }

    const retryAvailableAt = Number(message.retryAvailableAt || 0);
    if (retryAvailableAt > Date.now()) {
      return `
        <button class="aapv-message__retry" type="button" data-action="retry-turn" data-turn-id="${safeText(message.turnId)}" disabled aria-disabled="true">
          ${safeText(retryCountdownLabel(retryAvailableAt))}
        </button>
      `;
    }

    return `
      <button class="aapv-message__retry" type="button" data-action="retry-turn" data-turn-id="${safeText(message.turnId)}">
        Reintentar
      </button>
    `;
  };

  const renderCitations = (items, title = "Recomendaciones") => {
    if (items.length === 0) {
      return "";
    }

    const countLabel = items.length === 1 ? "1 producto" : `${items.length} productos`;
    const affordance = items.length > 1
      ? `<span class="aapv-product-carousel__hint" aria-hidden="true">Desliza</span>`
      : "";

    return `
      <div class="aapv-product-carousel ${items.length === 1 ? "aapv-product-carousel--single" : "aapv-product-carousel--multi"}" aria-label="${safeText(title)}">
        <div class="aapv-product-carousel__header">
          <span>${safeText(title)}</span>
          <span>${safeText(countLabel)}</span>
        </div>
        <div class="aapv-product-carousel__rail" tabindex="0" aria-label="Carrusel de ${safeText(countLabel)}">
          ${items.map(renderCitation).join("")}
        </div>
        ${affordance}
      </div>
    `;
  };

  const renderCitation = (citation) => {
    const tag = citation.url ? "a" : "article";
    const href = citation.url ? ` href="${safeText(citation.url)}" target="_blank" rel="noopener noreferrer"` : "";
    const image = renderProductImage(citation);
    const price = citation.price ? `<span class="aapv-product-card__price">${safeText(citation.price)}</span>` : "";
    const stock = citation.stock ? `<span class="aapv-product-card__stock">${safeText(citation.stock)}</span>` : "";
    const reason = citation.reason
      ? `<span class="aapv-product-card__reason">${safeText(citation.reason)}</span>`
      : "";
    const action = citation.url ? `<span class="aapv-product-card__action">Ver producto</span>` : "";

    return `
      <${tag} class="aapv-product-card"${href}>
        ${image}
        <span class="aapv-product-card__body">
          <span class="aapv-product-card__title">${safeText(citation.title)}</span>
          <span class="aapv-product-card__meta">${price}${stock}</span>
          ${reason}
          ${action}
        </span>
      </${tag}>
    `;
  };

  const renderProductImage = (citation) => {
    if (citation.imageUrl) {
      return `<img class="aapv-product-card__image" data-role="product-image" src="${safeText(citation.imageUrl)}" alt="" loading="lazy" referrerpolicy="no-referrer" />`;
    }

    return renderProductImageFallback();
  };

  const renderProductImageFallback = () =>
    `<span class="aapv-product-card__image aapv-product-card__image--empty" data-role="product-image-fallback" aria-hidden="true">${renderAssistantGlyph()}</span>`;

  const normalizeCitations = (citations) =>
    citations
      .filter((citation) => citation && citation.title)
      .slice(0, 5)
      .map((citation) => {
        const currency = citation.currency ? `${citation.currency} ` : "";
        const localPrice = citation.price ? `${currency}${citation.price}` : null;
        const referenceCurrency = citation.reference_currency ? `${citation.reference_currency} ` : "";
        const referencePrice = citation.reference_price
          ? `Ref. ${referenceCurrency}${citation.reference_price}`
          : null;
        const price = [localPrice, referencePrice].filter(Boolean).join(" / ") || null;
        let stock = null;

        if (citation.purchasable === false || citation.available === false) {
          stock = "No disponible";
        } else if (citation.in_stock === true) {
          stock = "En stock";
        } else if (citation.in_stock === false) {
          stock = "Sin stock";
        }

        return {
          title: citation.title,
          url: safeUrl(citation.url),
          imageUrl: safeUrl(citation.image_url || citation.imageUrl),
          price,
          stock,
          reason: citation.reason || citation.match_reason || null
        };
      });

  const normalizeIntentText = (value) =>
    String(value || "")
      .toLowerCase()
      .normalize("NFD")
      .replace(/[\u0300-\u036f]/g, "");

  const presentCitations = (citations, presentation) => {
    const mode = presentation?.mode;

    if (!["recommended", "related"].includes(mode)) {
      return { items: [], title: "Recomendaciones" };
    }

    return {
      items: normalizeCitations(citations),
      title: mode === "related" ? "Productos relacionados" : "Recomendaciones"
    };
  };

  const previewCitations = (count = state.previewProductCount) =>
    [
      {
        key: "P1",
        title: "Camiseta casual de algodon",
        url: "https://example.com/products/camiseta-casual-algodon",
        image_url: null,
        price: "USD 24.99",
        in_stock: true,
        reason: "Coincide con una busqueda de ropa casual"
      },
      {
        key: "P2",
        title: "Sneakers urbanos blancos",
        url: "https://example.com/products/sneakers-urbanos-blancos",
        image_url: null,
        price: "USD 59.00",
        in_stock: true,
        reason: "Opcion popular para combinar con outfits diarios"
      },
      {
        key: "P3",
        title: "Mochila compacta impermeable",
        url: "https://example.com/products/mochila-compacta-impermeable",
        image_url: null,
        price: "USD 38.50",
        in_stock: true,
        reason: "Buena alternativa para uso diario y viajes cortos"
      },
      {
        key: "P4",
        title: "Gorra clasica ajustable",
        url: "https://example.com/products/gorra-clasica-ajustable",
        image_url: null,
        price: "USD 18.00",
        in_stock: true,
        reason: "Complemento ligero para recomendaciones de estilo"
      },
      {
        key: "P5",
        title: "Botella termica de acero",
        url: "https://example.com/products/botella-termica-acero",
        image_url: null,
        price: "USD 21.75",
        in_stock: false,
        reason: "Ejemplo de tarjeta con disponibilidad limitada"
      }
    ].slice(0, boundedPreviewProductCount(count, 3));

  const groundingFromPayload = (payload) =>
    payload?.grounding || payload?.assistant_response?.metadata?.grounding || {};

  const citationsFromPayload = (payload) => {
    const grounding = groundingFromPayload(payload);
    return Array.isArray(grounding.citations) ? grounding.citations : [];
  };

  const presentationFromPayload = (payload) => {
    const presentation = groundingFromPayload(payload).presentation || {};
    const mode = presentation.mode;

    return {
      mode: ["none", "related", "recommended"].includes(mode) ? mode : "none"
    };
  };

  const previewProductCountFromPrompt = (content) => {
    const normalized = normalizeIntentText(content);
    const asksForPreview = normalized.includes("vista previa") || normalized.includes("preview");
    const asksForProducts = normalized.includes("producto") || normalized.includes("recomendacion");

    if (!asksForPreview || !asksForProducts) {
      return null;
    }

    const match = normalized.match(/\b([1-5])\b/);
    return boundedPreviewProductCount(match?.[1], state.previewProductCount);
  };

  const withPreviewPrompts = (config) => {
    if (!state.preview || !config) {
      return config;
    }

    const prompts = Array.isArray(config.suggested_prompts) ? config.suggested_prompts : [];
    const previewPrompt = previewProductPrompt();

    return {
      ...config,
      suggested_prompts: [
        previewPrompt,
        ...prompts.filter((prompt) => normalizeIntentText(prompt) !== normalizeIntentText(previewPrompt))
      ].slice(0, 5)
    };
  };

  const renderStatus = () => {
    if (!state.statusText) {
      return "";
    }

    const active = ["searching", "streaming", "cancelling"].includes(state.status);
    const indicator = active ? `<span class="aapv-status__indicator" aria-hidden="true"></span>` : "";

    return `
      <div class="aapv-status aapv-status--${safeText(state.status)}" role="status">
        ${indicator}
        <span class="aapv-status__text">${safeText(state.statusText)}</span>
      </div>
    `;
  };

  const hasSessionMenu = () => state.messages.length > 0 || state.sessionId;
  const hasRestoredPendingTurn = () => state.messages.some((message) => message.restoredPending === true);
  const activeStreamingAssistant = () =>
    [...state.messages].reverse().find((message) => message.role === "assistant" && message.streaming);

  const renderHeaderMenu = () => {
    if (!hasSessionMenu()) {
      return "";
    }

    return `
      <div class="aapv-header-menu">
        <button class="aapv-icon-button aapv-icon-button--menu" type="button" data-action="toggle-menu" aria-label="Abrir opciones del chat" aria-haspopup="menu" aria-expanded="${state.menuOpen ? "true" : "false"}">
          <span aria-hidden="true">...</span>
        </button>
        ${
          state.menuOpen
            ? `<div class="aapv-header-menu__surface" role="menu" aria-label="Opciones del chat">
                <button class="aapv-header-menu__item" type="button" data-action="new-chat" role="menuitem">Nuevo chat</button>
              </div>`
            : ""
        }
      </div>
    `;
  };

  const renderPanel = () => {
    const disabled = state.streaming || hasRestoredPendingTurn() || state.status === "disabled";
    const cancelling = activeStreamingAssistant()?.cancelRequested === true;

    return `
      <section class="aapv-panel" style="--aapv-primary:${safeText(primaryColor())}" aria-label="Chat de soporte">
        <header class="aapv-panel__header">
          <div class="aapv-avatar" aria-hidden="true">${renderAvatar()}</div>
          <div class="aapv-panel__title">
            <p class="aapv-kicker">${safeText(assistantKicker())}</p>
            <h1>${safeText(launcherLabel())}</h1>
          </div>
          <span class="aapv-live-pill" data-state="${safeText(state.status)}">${safeText(assistantStatus())}</span>
          ${renderHeaderMenu()}
          <button class="aapv-icon-button" type="button" data-action="close" aria-label="Cerrar chat">
            <span aria-hidden="true">x</span>
          </button>
        </header>
        <div class="aapv-thread-wrap">
          <div class="aapv-thread" id="aapv-thread" aria-live="polite">
            ${renderMessages()}
          </div>
          ${
            state.showJumpToBottom
              ? `<button class="aapv-jump-latest" type="button" data-action="jump-bottom">Nueva respuesta</button>`
              : ""
          }
        </div>
        ${renderStatus()}
        <form class="aapv-composer" data-role="composer">
          <label class="aapv-sr-only" for="aapv-message-input">Mensaje</label>
          <textarea id="aapv-message-input" rows="1" maxlength="1200" placeholder="${safeText(inputPlaceholder())}" ${disabled ? "disabled" : ""}>${safeText(state.input)}</textarea>
          ${
            state.streaming
              ? `<button class="aapv-send aapv-send--secondary" type="button" data-action="cancel" ${cancelling ? "disabled aria-disabled=\"true\"" : ""}>${cancelling ? "Deteniendo" : "Detener"}</button>`
              : `<button class="aapv-send" type="submit" ${disabled ? "disabled" : ""}>Enviar</button>`
          }
        </form>
        <p class="aapv-retention-notice">Al usar el chat aceptas conservar mensajes filtrados hasta 30 días para investigar errores y seguridad.</p>
      </section>
    `;
  };

  const isThreadNearBottom = (thread) =>
    !thread || thread.scrollHeight - thread.scrollTop - thread.clientHeight <= SCROLL_PIN_THRESHOLD;

  const captureThreadSnapshot = () => {
    const thread = document.getElementById("aapv-thread");

    if (!thread) {
      return null;
    }

    return {
      distanceFromBottom: Math.max(0, thread.scrollHeight - thread.scrollTop - thread.clientHeight),
      nearBottom: isThreadNearBottom(thread)
    };
  };

  const syncThreadScroll = (snapshot) => {
    const thread = document.getElementById("aapv-thread");

    if (!thread) {
      state.forceScrollBottom = false;
      return;
    }

    const shouldPin = state.forceScrollBottom || !snapshot || snapshot.nearBottom;

    const applyScroll = () => {
      if (shouldPin) {
        thread.scrollTop = thread.scrollHeight;
        state.threadPinned = true;
        state.showJumpToBottom = false;
      } else {
        thread.scrollTop = Math.max(0, thread.scrollHeight - snapshot.distanceFromBottom - thread.clientHeight);
        state.threadPinned = isThreadNearBottom(thread);
      }

      state.forceScrollBottom = false;
    };

    applyScroll();
    window.requestAnimationFrame(applyScroll);
  };

  const render = () => {
    const threadSnapshot = captureThreadSnapshot();

    if (threadSnapshot?.nearBottom) {
      state.showJumpToBottom = false;
    } else if (state.open && state.streaming) {
      state.showJumpToBottom = true;
    }

    root.dataset.layout = state.layout;
    root.dataset.open = state.open ? "true" : "false";
    root.dataset.canHover = state.canHover ? "true" : "false";
    root.dataset.closing = state.closeRenderTimer ? "true" : "false";

    if (state.status === "disabled") {
      root.innerHTML = "";
      postResize();
      return;
    }

    root.innerHTML = state.open ? renderPanel() : renderLauncher();
    bindEvents();
    postResize();
    scheduleRetryCooldownRender();
    syncThreadScroll(threadSnapshot);
    maybeRefocusComposer();
  };

  const scheduleRetryCooldownRender = () => {
    if (state.retryCooldownTimer) {
      return;
    }

    const now = Date.now();
    const nextAvailableAt = state.messages
      .map((message) => Number(message.retryAvailableAt || 0))
      .filter((availableAt) => availableAt > now)
      .sort((first, second) => first - second)[0];

    if (!nextAvailableAt) {
      return;
    }

    const delay = Math.min(Math.max(nextAvailableAt - now, 250), 1000);
    state.retryCooldownTimer = window.setTimeout(() => {
      state.retryCooldownTimer = null;
      render();
    }, delay);
  };

  const bindEvents = () => {
    const launcher = root.querySelector("[data-action='open']");
    launcher?.addEventListener("click", openPanel);
    launcher?.addEventListener("pointerenter", (event: PointerEvent) => {
      if (event.pointerType === "mouse") {
        setLauncherExpanded(true);
      }
    });
    launcher?.addEventListener("pointerleave", (event: PointerEvent) => {
      if (event.pointerType === "mouse") {
        setLauncherExpanded(false);
      }
    });
    launcher?.addEventListener("focus", () => setLauncherExpanded(true));
    launcher?.addEventListener("blur", () => setLauncherExpanded(false));
    root.querySelector("[data-action='toggle-menu']")?.addEventListener("click", (event) => {
      event.stopPropagation();
      state.menuOpen = !state.menuOpen;
      render();
    });
    root.querySelector("[data-action='close']")?.addEventListener("click", closePanel);
    root.querySelector("[data-action='new-chat']")?.addEventListener("click", resetChatSession);
    root.querySelector("[data-action='cancel']")?.addEventListener("click", cancelStream);
    root.querySelector("[data-action='jump-bottom']")?.addEventListener("click", jumpToBottom);
    root.querySelectorAll<HTMLElement>("[data-action='retry-turn']").forEach((button) => {
      button.addEventListener("click", () => {
        retryTurn(button.dataset.turnId || "");
      });
    });

    root.querySelector(".aapv-panel")?.addEventListener("click", (event) => {
      const target = event.target instanceof Element ? event.target : null;
      if (state.menuOpen && !target?.closest(".aapv-header-menu")) {
        state.menuOpen = false;
        render();
      }
    });

    const thread = root.querySelector<HTMLElement>("#aapv-thread");
    thread?.addEventListener("scroll", () => {
      const pinned = isThreadNearBottom(thread);
      state.threadPinned = pinned;

      if (pinned && state.showJumpToBottom) {
        state.showJumpToBottom = false;
        render();
      }
    });

    root.querySelectorAll<HTMLElement>("[data-prompt]").forEach((button) => {
      button.addEventListener("click", () => {
        sendMessage(button.dataset.prompt || "");
      });
    });

    bindProductImageFallbacks();

    const form = root.querySelector<HTMLFormElement>("[data-role='composer']");
    const input = root.querySelector<HTMLTextAreaElement>("#aapv-message-input");

    input?.addEventListener("input", (event) => {
      const target = event.target as HTMLTextAreaElement;
      state.input = target.value;
      syncComposerInput(target);
      postResize();
    });

    input?.addEventListener("keydown", (event: KeyboardEvent) => {
      if (event.key === "Enter" && !event.shiftKey) {
        event.preventDefault();
        form?.requestSubmit();
      }
    });

    form?.addEventListener("submit", (event) => {
      event.preventDefault();
      sendMessage(input?.value || "");
    });

    syncComposerInput(input);
    if (input) {
      window.requestAnimationFrame(() => syncComposerInput(input));
    }
  };

  const bindProductImageFallbacks = () => {
    root.querySelectorAll<HTMLImageElement>("[data-role='product-image']").forEach((image) => {
      const replace = () => replaceFailedProductImage(image);

      image.addEventListener("error", replace, { once: true });

      if (image.complete && image.naturalWidth === 0) {
        replace();
      }
    });
  };

  const replaceFailedProductImage = (image: HTMLImageElement) => {
    if (!image?.isConnected || image.dataset.fallbackApplied === "true") {
      return;
    }

    image.dataset.fallbackApplied = "true";

    const fallback = document.createElement("span");
    fallback.className = "aapv-product-card__image aapv-product-card__image--empty";
    fallback.dataset.role = "product-image-fallback";
    fallback.setAttribute("aria-hidden", "true");
    fallback.innerHTML = renderAssistantGlyph();
    image.replaceWith(fallback);
  };

  const canUseLauncherExpansion = () => state.layout === "desktop" && state.canHover;

  const shouldAutoFocusComposer = () => state.layout === "desktop" && state.canHover;

  const syncComposerInput = (input: HTMLTextAreaElement | null, allowDeferred = true) => {
    if (!input) {
      return;
    }

    if (!input.value) {
      input.style.height = `${COMPOSER_MIN_HEIGHT}px`;
      input.style.overflowY = "hidden";
      return;
    }

    const contentWidth = composerContentWidth(input);
    if (contentWidth < 24) {
      input.style.height = `${COMPOSER_MIN_HEIGHT}px`;
      input.style.overflowY = "hidden";

      if (allowDeferred) {
        window.requestAnimationFrame(() => syncComposerInput(input, false));
      }

      return;
    }

    const visualLines = estimateComposerVisualLines(input, contentWidth);
    if (visualLines <= 1) {
      input.style.height = `${COMPOSER_MIN_HEIGHT}px`;
      input.style.overflowY = "hidden";
      return;
    }

    input.style.height = `${COMPOSER_MIN_HEIGHT}px`;
    const nextHeight = Math.min(Math.max(input.scrollHeight, COMPOSER_MIN_HEIGHT), COMPOSER_MAX_HEIGHT);
    input.style.height = `${nextHeight}px`;
    input.style.overflowY = input.scrollHeight > COMPOSER_MAX_HEIGHT ? "auto" : "hidden";
  };

  const composerContentWidth = (input: HTMLTextAreaElement) => {
    const style = window.getComputedStyle(input);
    const paddingX = parseFloat(style.paddingLeft || "0") + parseFloat(style.paddingRight || "0");

    return input.clientWidth - paddingX;
  };

  let composerMeasureContext: CanvasRenderingContext2D | null = null;

  const estimateComposerVisualLines = (input: HTMLTextAreaElement, availableWidth: number) => {
    const value = String(input.value || "");
    if (!value) {
      return 0;
    }

    const style = window.getComputedStyle(input);
    availableWidth = Math.max(1, availableWidth);
    const context = composerMeasureContext || document.createElement("canvas").getContext("2d");
    composerMeasureContext = context;

    if (context) {
      context.font = style.font || `${style.fontSize || "16px"} ${style.fontFamily || "sans-serif"}`;
    }

    return value.split("\n").reduce((total, line) => {
      const text = line || " ";
      const measuredWidth = context ? context.measureText(text).width : text.length * 8;
      return total + Math.max(1, Math.ceil(measuredWidth / availableWidth));
    }, 0);
  };

  const maybeRefocusComposer = () => {
    if (!state.refocusComposer) {
      return;
    }

    state.refocusComposer = false;

    if (!state.open || state.streaming || !shouldAutoFocusComposer()) {
      return;
    }

    window.requestAnimationFrame(() => {
      root.querySelector<HTMLElement>("#aapv-message-input")?.focus();
    });
  };

  const setLauncherExpanded = (expanded) => {
    const next = expanded && canUseLauncherExpansion();
    if (state.open || state.launcherExpanded === next) {
      return;
    }

    state.launcherExpanded = next;
    render();
  };

  const loadUiState = () => {
    const stored = readJson<{ ts?: number; open?: boolean; unreadCount?: string | number }>(uiStorageKey());
    if (!stored || Date.now() - Number(stored.ts || 0) > UI_TTL_MS) {
      return;
    }

    state.open = stored.open === true;
    state.unreadCount = Math.max(0, Number.parseInt(String(stored.unreadCount || "0"), 10) || 0);
  };

  const saveUiState = () => {
    writeJson(uiStorageKey(), { open: state.open, unreadCount: state.unreadCount, ts: Date.now() });
  };

  const prefersReducedMotion = () =>
    window.matchMedia?.("(prefers-reduced-motion: reduce)")?.matches === true;

  const clearCloseRenderTimer = () => {
    if (state.closeRenderTimer) {
      window.clearTimeout(state.closeRenderTimer);
      state.closeRenderTimer = null;
    }
    root.dataset.closing = "false";
  };

  const openPanel = () => {
    clearCloseRenderTimer();
    state.open = true;
    state.menuOpen = false;
    state.launcherExpanded = false;
    state.unreadCount = 0;
    saveUiState();
    if (state.status === "ready") {
      state.statusText = "";
    }
    state.forceScrollBottom = true;
    render();
    refreshSessionSnapshot().catch(() => {
      // Session refresh is recovery-only; opening the panel should still work offline.
    });
    if (shouldAutoFocusComposer()) {
      window.requestAnimationFrame(() => {
        root.querySelector<HTMLElement>("#aapv-message-input")?.focus();
      });
    }
  };

  const closePanel = () => {
    state.open = false;
    state.menuOpen = false;
    state.launcherExpanded = false;
    saveUiState();
    root.dataset.open = "false";
    root.dataset.closing = "true";
    root.innerHTML = "";
    postResize();
    state.closeRenderTimer = window.setTimeout(() => {
      state.closeRenderTimer = null;
      root.dataset.closing = "false";
      render();
    }, prefersReducedMotion() ? 0 : CLOSE_RENDER_DELAY_MS);
  };

  const jumpToBottom = () => {
    state.showJumpToBottom = false;
    state.forceScrollBottom = true;
    render();
  };

  const cancelStream = async () => {
    const current = activeStreamingAssistant();

    if (!current || current.cancelRequested === true) {
      return;
    }

    if (current.turnId && state.sessionId && state.widgetToken) {
      current.cancelRequested = true;
      clearWorkflowWaitTimers();
      setAssistantWorkflowProgress(current, "cancelling");

      try {
        await requestTurnCancellation(state.sessionId, current.turnId);
      } catch (_error) {
        current.cancelRequested = false;
        setStatus("streaming", current.pendingLabel || workflowProgressForPhase(DEFAULT_WORKFLOW_PHASE).label);
      }

      return;
    }

    if (state.abortController) {
      state.abortController.abort();
      state.abortController = null;
    }

    state.streaming = false;
    clearWorkflowWaitTimers();
    current.streaming = false;
    current.content = current.content || "Respuesta detenida.";
    current.pendingLabel = "";
    current.workflowTrail = [];
    current.cancelRequested = false;
    current.cancelled = true;
    setStatus("cancelled", "Respuesta detenida.");
  };

  const requestTurnCancellation = async (sessionId, turnId) => {
    const response = await fetch(
      apiUrl(
        `${apiBasePath()}/sessions/${encodeURIComponent(sessionId)}/turns/${encodeURIComponent(turnId)}/cancel`
      ),
      {
        method: "POST",
        headers: headers(),
        body: JSON.stringify(scopePayload())
      }
    );

    if (!response.ok) {
      throw publicError(await response.json().catch(() => null));
    }

    return response.json();
  };

  const clearRetryCooldownTimer = () => {
    if (state.retryCooldownTimer) {
      window.clearTimeout(state.retryCooldownTimer);
      state.retryCooldownTimer = null;
    }
  };

  const invalidateSessionRefresh = () => {
    state.sessionRefreshGeneration += 1;
    state.sessionRefreshController?.abort();
    state.sessionRefreshController = null;
    state.sessionRefreshPromise = null;
  };

  const resetChatSession = () => {
    if (state.streaming) {
      return;
    }

    removeStorage(storageKey());
    clearTerminalRefresh();
    clearErrorRecoveryRefresh();
    clearWorkflowWaitTimers();
    clearRetryCooldownTimer();
    invalidateSessionRefresh();
    state.sessionId = null;
    state.messages = [];
    state.input = "";
    state.restoringSession = false;
    state.restorePromise = null;
    state.sessionRefreshPromise = null;
    state.menuOpen = false;
    state.unreadCount = 0;
    state.forceScrollBottom = true;
    setStatus(state.config?.enabled === false ? "disabled" : "ready", "");
    saveUiState();
  };

  const ensureSession = async () => {
    if (state.sessionId) {
      return state.sessionId;
    }

    const existing = readStoredText(storageKey());
    const payload = {
      ...scopePayload(),
      session_id: existing || undefined,
      metadata: { locale: state.config?.locale || "es-VE" }
    };

    const response = await fetch(apiUrl(`${apiBasePath()}/sessions`), {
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
    state.restoringSession = false;
    writeStoredText(storageKey(), state.sessionId);
    hydrateMessages(data.messages || []);
    hydrateTurns(data.turns || []);
    syncProgressFromTurns(data.turns || []);
    return state.sessionId;
  };

  const restoreSession = async () => {
    if (state.preview || state.sessionId || !state.widgetToken) {
      state.restoringSession = false;
      return;
    }

    const existing = readStoredText(storageKey());
    if (!existing) {
      state.restoringSession = false;
      return;
    }

    if (state.restorePromise) {
      return state.restorePromise;
    }

    state.restoringSession = true;
    render();

    state.restorePromise = (async () => {
      const response = await fetch(
        apiUrl(
          `${apiBasePath()}/sessions/${encodeURIComponent(existing)}?${scopeQuery()}`
        ),
        { headers: headers() }
      );

      const data = await response.json();
      if (!response.ok) {
        const error = publicError(data);
        if (["not_found", "session_expired", "session_closed"].includes(error.code)) {
          removeStorage(storageKey());
          state.restoringSession = false;
          return;
        }
        throw error;
      }

      state.sessionId = data.session.id;
      state.restoringSession = false;
      hydrateMessages(data.messages || []);
      hydrateTurns(data.turns || []);
      syncProgressFromTurns(data.turns || []);
      scheduleTerminalRefresh(data.turns || []);
    })();

    try {
      await state.restorePromise;
    } finally {
      state.restoringSession = false;
      state.restorePromise = null;
      render();
    }
  };

  const refreshSessionSnapshot = async (opts: { force?: boolean } = {}) => {
    const force = opts.force === true;

    if (state.preview || !state.sessionId || !state.widgetToken || (state.streaming && !force)) {
      return;
    }

    if (state.sessionRefreshPromise) {
      return state.sessionRefreshPromise;
    }

    const generation = state.sessionRefreshGeneration;
    const sessionId = state.sessionId;
    const controller = new AbortController();

    const refreshPromise = (async () => {
      const hadRestoredPending = hasRestoredPendingTurn();
      const response = await fetch(
        apiUrl(
          `${apiBasePath()}/sessions/${encodeURIComponent(sessionId)}?${scopeQuery()}`
        ),
        { headers: headers(), signal: controller.signal }
      );

      const data = await response.json();
      if (!response.ok) {
        throw publicError(data);
      }

      if (
        generation !== state.sessionRefreshGeneration ||
        sessionId !== state.sessionId ||
        state.streaming
      ) {
        return;
      }

      replaceMessagesFromSnapshot(data.messages || []);
      hydrateTurns(data.turns || []);
      syncProgressFromTurns(data.turns || []);
      scheduleTerminalRefresh(data.turns || []);

      if (hadRestoredPending && !hasRestoredPendingTurn() && (!state.open || !state.frameVisible)) {
        state.unreadCount = Math.min(10, state.unreadCount + 1);
        saveUiState();
      }

      render();
    })();

    state.sessionRefreshController = controller;
    state.sessionRefreshPromise = refreshPromise;

    try {
      await refreshPromise;
    } finally {
      if (state.sessionRefreshPromise === refreshPromise) {
        state.sessionRefreshPromise = null;
        state.sessionRefreshController = null;
      }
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
        sequence: message.sequence,
        content: message.content_redacted || "",
        citations: message.role === "assistant" ? citationsFromPayload({ assistant_response: message }) : [],
        presentation:
          message.role === "assistant"
            ? presentationFromPayload({ assistant_response: message })
            : { mode: "none" },
        inserted_at: message.inserted_at,
        streaming: false,
        ...clearedRetryState()
      }));
  };

  const replaceMessagesFromSnapshot = (messages) => {
    if (!Array.isArray(messages)) {
      return;
    }

    state.messages = messages
      .filter((message) => message && ["user", "assistant"].includes(message.role))
      .map((message) => ({
        role: message.role,
        sequence: message.sequence,
        content: message.content_redacted || "",
        citations: message.role === "assistant" ? citationsFromPayload({ assistant_response: message }) : [],
        presentation:
          message.role === "assistant"
            ? presentationFromPayload({ assistant_response: message })
            : { mode: "none" },
        inserted_at: message.inserted_at,
        streaming: false,
        ...clearedRetryState()
      }));
  };

  const pendingLabelForTurn = (turn) => {
    const progress = workflowProgressFromTurn(turn);
    if (progress) return progress.label;
    return "Buscando en el catalogo...";
  };

  const isNonTerminalTurn = (turn) => turn && ["queued", "running"].includes(turn.status);

  const syncProgressFromTurns = (turns) => {
    if (!Array.isArray(turns)) {
      return;
    }

    const activeTurn = [...turns].reverse().find(isNonTerminalTurn);

    if (!activeTurn) {
      clearWorkflowWaitTimers();
      if (
        !state.streaming &&
        !hasRestoredPendingTurn() &&
        ["searching", "streaming", "degraded"].includes(state.status)
      ) {
        state.status = "ready";
        state.statusText = "";
      }
      return;
    }

    if (activeTurn.cancellation_requested === true) {
      state.status = "cancelling";
      state.statusText = workflowProgressFromTurn(activeTurn)?.label || "Deteniendo respuesta";
      return;
    }

    if (activeTurn.public_status === "tool_running") {
      state.status = "searching";
      state.statusText = workflowProgressFromTurn(activeTurn)?.label || normalizeToolActivityText(activeTurn.tool_activity_text);
      return;
    }

    if (activeTurn.public_status === "thinking") {
      state.status = "streaming";
      state.statusText = workflowProgressFromTurn(activeTurn)?.label || "Generando respuesta...";
      return;
    }

    state.status = "searching";
    state.statusText = "Buscando en el catalogo...";
  };

  const clearTerminalRefresh = () => {
    if (state.terminalRefreshTimer) {
      window.clearTimeout(state.terminalRefreshTimer);
      state.terminalRefreshTimer = null;
    }
    state.terminalRefreshAttempts = 0;
  };

  const clearErrorRecoveryRefresh = () => {
    if (state.errorRecoveryRefreshTimer) {
      window.clearTimeout(state.errorRecoveryRefreshTimer);
      state.errorRecoveryRefreshTimer = null;
    }
    state.errorRecoveryRefreshAttempts = 0;
  };

  const scheduleTerminalRefresh = (turns) => {
    const hasNonTerminal = Array.isArray(turns) && turns.some(isNonTerminalTurn);

    if (!hasNonTerminal) {
      clearTerminalRefresh();
      return;
    }

    if (state.terminalRefreshTimer || state.terminalRefreshAttempts >= TERMINAL_REFRESH_MAX_ATTEMPTS) {
      return;
    }

    state.terminalRefreshTimer = window.setTimeout(async () => {
      state.terminalRefreshTimer = null;
      state.terminalRefreshAttempts += 1;
      await refreshSessionSnapshot({ force: true }).catch(() => {
        scheduleTerminalRefresh(turns);
      });
    }, terminalRefreshDelay());
  };

  const terminalRefreshDelay = () => {
    const multiplier = Math.max(1, state.terminalRefreshAttempts + 1);
    return Math.min(TERMINAL_REFRESH_MAX_INTERVAL_MS, TERMINAL_REFRESH_BASE_INTERVAL_MS * multiplier);
  };

  const errorRecoveryRefreshDelay = () => {
    const multiplier = Math.max(1, state.errorRecoveryRefreshAttempts + 1);
    return Math.min(
      ERROR_RECOVERY_REFRESH_MAX_INTERVAL_MS,
      ERROR_RECOVERY_REFRESH_BASE_INTERVAL_MS * multiplier
    );
  };

  const hasRetryableMessageForTurn = (turnId) =>
    Boolean(turnId) && state.messages.some((message) => message.turnId === turnId && message.retryable);

  const scheduleErrorRecoveryRefresh = (turnId) => {
    if (
      state.preview ||
      !state.sessionId ||
      !state.widgetToken ||
      !turnId ||
      state.errorRecoveryRefreshTimer ||
      state.errorRecoveryRefreshAttempts >= ERROR_RECOVERY_REFRESH_MAX_ATTEMPTS
    ) {
      return;
    }

    state.errorRecoveryRefreshTimer = window.setTimeout(async () => {
      state.errorRecoveryRefreshTimer = null;
      state.errorRecoveryRefreshAttempts += 1;

      await refreshSessionSnapshot({ force: true }).catch(() => {
        // Recovery refreshes are best-effort; the retry CTA remains available.
      });

      if (hasRetryableMessageForTurn(turnId)) {
        scheduleErrorRecoveryRefresh(turnId);
      } else {
        state.errorRecoveryRefreshAttempts = 0;
      }
    }, errorRecoveryRefreshDelay());
  };

  const hydrateTurns = (turns) => {
    if (!Array.isArray(turns) || turns.length === 0) {
      return;
    }

    turns.forEach((turn) => {
      if (!turn?.id || !turn.user_sequence) {
        return;
      }

      const hydratedIndex = state.messages.findIndex((message) => message.turnId === turn.id);
      const userIndex = state.messages.findIndex(
        (message) => message.role === "user" && message.sequence === turn.user_sequence
      );
      const nextUserIndex = state.messages.findIndex(
        (message, index) => index > userIndex && message.role === "user"
      );
      const assistantAfterUserIndex = state.messages.findIndex(
        (message, index) =>
          message.role === "assistant" &&
          index > userIndex &&
          (nextUserIndex < 0 || index < nextUserIndex)
      );
      const sequencedAssistantIndex =
        turn.assistant_sequence == null
          ? -1
          : state.messages.findIndex(
              (message) =>
                message.role === "assistant" && message.sequence === turn.assistant_sequence
            );
      const assistantIndex =
        sequencedAssistantIndex >= 0 ? sequencedAssistantIndex : assistantAfterUserIndex;

      if (turn.status === "completed" && sequencedAssistantIndex >= 0) {
        const assistant = state.messages[sequencedAssistantIndex];

        assistant.turnId = turn.id;
        assistant.streaming = false;
        assistant.restoredPending = false;
        Object.assign(assistant, clearedRetryState());

        if (hydratedIndex >= 0 && hydratedIndex !== sequencedAssistantIndex) {
          state.messages.splice(hydratedIndex, 1);
        }

        return;
      }

      if (hydratedIndex >= 0 || userIndex < 0 || assistantIndex >= 0) {
        return;
      }

      if (turn.status === "failed") {
        const error = publicError({ error: turn.error || { code: "assistant_unavailable" }, turn });

        state.messages.splice(userIndex + 1, 0, {
          role: "assistant",
          content: fallbackText(error),
          citations: [],
          presentation: { mode: "none" },
          inserted_at: turn.completed_at || turn.inserted_at,
          streaming: false,
          turnId: turn.id,
          ...failedRetryState(turn.id, providerRetryAvailableAt(error))
        });
      } else if (turn.status === "cancelled") {
        state.messages.splice(userIndex + 1, 0, {
          role: "assistant",
          content: "Respuesta detenida.",
          citations: [],
          presentation: { mode: "none" },
          inserted_at: turn.completed_at || turn.inserted_at,
          streaming: false,
          turnId: turn.id,
          cancelled: true,
          cancelRequested: false,
          ...failedRetryState(turn.id, null)
        });
      } else if (isNonTerminalTurn(turn)) {
        const progress = workflowProgressFromTurn(turn) || workflowProgressForPhase(DEFAULT_WORKFLOW_PHASE);
        const assistant = {
          role: "assistant",
          content: "",
          citations: [],
          presentation: { mode: "none" },
          inserted_at: turn.inserted_at,
          pendingLabel: progress.label,
          workflowTrail: [progress],
          streaming: true,
          restoredPending: true,
          turnId: turn.id,
          cancelRequested: turn.cancellation_requested === true,
          ...clearedRetryState()
        };

        state.messages.splice(userIndex + 1, 0, assistant);
        scheduleWorkflowWaitTimers(assistant, turn.inserted_at);
      }
    });
  };

  const sendMessage = async (rawContent) => {
    const content = (rawContent || "").trim();
    if (!content || state.streaming || hasRestoredPendingTurn()) {
      return;
    }

    state.input = "";
    if (state.preview && !state.widgetToken) {
      const previewProductCount = previewProductCountFromPrompt(content);
      const isProductPreview = previewProductCount != null;

      state.messages.push({ role: "user", content, inserted_at: nowIso() });
      state.messages.push({
        role: "assistant",
        content: isProductPreview
          ? `Vista previa: renderizando ${previewProductCount} ${previewProductCount === 1 ? "producto recomendado" : "productos recomendados"} con el diseno final de tarjetas.`
          : "Vista previa: instala un widget token para probar respuestas reales desde la tienda.",
        citations: isProductPreview ? previewCitations(previewProductCount) : [],
        presentation: { mode: isProductPreview ? "recommended" : "none" },
        inserted_at: nowIso(),
        streaming: false
      });
      state.forceScrollBottom = true;
      markAssistantReady("");
      return;
    }

    try {
      await restoreSession();
    } catch (_error) {
      // A restore miss should not block a new customer message.
    }

    const clientTurnId = createClientTurnId();
    invalidateSessionRefresh();
    state.messages.push({ role: "user", content, inserted_at: nowIso() });
    const initialProgress = workflowProgressForPhase(DEFAULT_WORKFLOW_PHASE);
    const assistant = {
      role: "assistant",
      content: "",
      citations: [],
      presentation: { mode: "none" },
      inserted_at: nowIso(),
      pendingLabel: initialProgress.label,
      workflowTrail: [initialProgress],
      streaming: true,
      cancelRequested: false,
      cancelled: false,
      clientTurnId,
      turnId: null,
      ...clearedRetryState()
    };
    state.messages.push(assistant);
    state.streaming = true;
    state.forceScrollBottom = true;
    clearErrorRecoveryRefresh();
    scheduleWorkflowWaitTimers(assistant, assistant.inserted_at);
    setStatus("streaming", initialProgress.label);

    try {
      const sessionId = await ensureSession();
      await streamTurn(sessionId, content, assistant, clientTurnId);
      assistant.streaming = false;
      if (!assistant.cancelled) {
        markAssistantReady("");
      }
    } catch (error) {
      if (error.name === "AbortError") {
        clearWorkflowWaitTimers();
        return;
      }

      assistant.streaming = false;
      assistant.content = fallbackText(error);
      assistant.citations = [];
      assistant.pendingLabel = "";
      assistant.workflowTrail = [];
      assistant.cancelRequested = false;
      assistant.turnId = error.turn?.id || assistant.turnId;
      Object.assign(
        assistant,
        failedRetryState(assistant.turnId, providerRetryAvailableAt(error))
      );
      state.streaming = false;
      clearWorkflowWaitTimers();
      setStatus("error", statusText(error));
      scheduleErrorRecoveryRefresh(assistant.turnId);
    }
  };

  const markAssistantReady = (text) => {
    state.streaming = false;
    state.abortController = null;
    clearWorkflowWaitTimers();
    clearErrorRecoveryRefresh();
    if (!state.open || !state.frameVisible) {
      state.unreadCount = Math.min(10, state.unreadCount + 1);
      saveUiState();
    } else if (shouldAutoFocusComposer()) {
      state.refocusComposer = true;
    }
    setStatus("ready", text || "");
  };

  const retryTurn = async (turnId) => {
    if (!turnId || state.streaming) {
      return;
    }

    const assistant = state.messages.find((message) => message.turnId === turnId);
    if (!assistant) {
      return;
    }

    if (Number(assistant.retryAvailableAt || 0) > Date.now()) {
      scheduleRetryCooldownRender();
      return;
    }

    invalidateSessionRefresh();
    assistant.content = "";
    assistant.citations = [];
    assistant.presentation = { mode: "none" };
    const retryProgress = workflowProgressForPhase(DEFAULT_WORKFLOW_PHASE);
    assistant.inserted_at = nowIso();
    assistant.pendingLabel = retryProgress.label;
    assistant.workflowTrail = [retryProgress];
    assistant.streaming = true;
    assistant.cancelRequested = false;
    assistant.cancelled = false;
    Object.assign(assistant, clearedRetryState());
    state.streaming = true;
    state.forceScrollBottom = true;
    clearErrorRecoveryRefresh();
    scheduleWorkflowWaitTimers(assistant, assistant.inserted_at);
    setStatus("streaming", retryProgress.label);

    try {
      const sessionId = await ensureSession();
      await streamTurnRetry(sessionId, turnId, assistant);
      assistant.streaming = false;
      if (!assistant.cancelled) {
        markAssistantReady("");
      }
    } catch (error) {
      if (error.name === "AbortError") {
        clearWorkflowWaitTimers();
        return;
      }

      assistant.streaming = false;
      assistant.content = fallbackText(error);
      assistant.citations = [];
      assistant.pendingLabel = "";
      assistant.workflowTrail = [];
      assistant.cancelRequested = false;
      Object.assign(
        assistant,
        failedRetryState(error.turn?.id || assistant.turnId, providerRetryAvailableAt(error))
      );
      state.streaming = false;
      clearWorkflowWaitTimers();
      setStatus("error", statusText(error));
      scheduleErrorRecoveryRefresh(assistant.turnId);
    }
  };

  const consumeSseResponse = async (response, assistant) => {
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let buffer = "";
    let completed = false;

    const consumeEvent = (eventText) => {
      if (!eventText.trim()) {
        return;
      }

      const eventName = handleSseEvent(eventText, assistant);
      completed = ["completed", "cancelled"].includes(eventName) || completed;
    };

    while (true) {
      const { done, value } = await reader.read();
      buffer += decoder.decode(value || new Uint8Array(), { stream: !done });

      const events = buffer.split("\n\n");
      buffer = events.pop() || "";

      for (const eventText of events) {
        consumeEvent(eventText);
      }

      if (done) {
        consumeEvent(buffer);
        break;
      }
    }

    if (!completed) {
      throw publicError({
        code: "assistant_unavailable",
        message: "Assistant stream ended before completion"
      });
    }
  };

  const streamTurn = async (sessionId, content, assistant, clientTurnId) => {
    state.abortController = new AbortController();

    const response = await fetch(apiUrl(`${apiBasePath()}/sessions/${encodeURIComponent(sessionId)}/turns/stream`), {
      method: "POST",
      headers: headers(),
      body: JSON.stringify({
        ...scopePayload(),
        message: content,
        client_turn_id: clientTurnId,
        metadata: { locale: state.config?.locale || "es-VE" }
      }),
      signal: state.abortController.signal
    });

    if (!response.ok || !response.body) {
      throw publicError(await response.json().catch(() => null));
    }

    await consumeSseResponse(response, assistant);
  };

  const streamTurnRetry = async (sessionId, turnId, assistant) => {
    state.abortController = new AbortController();

    const response = await fetch(
      apiUrl(
        `${apiBasePath()}/sessions/${encodeURIComponent(sessionId)}/turns/${encodeURIComponent(turnId)}/retry/stream`
      ),
      {
        method: "POST",
        headers: headers(),
        body: JSON.stringify(scopePayload()),
        signal: state.abortController.signal
      }
    );

    if (!response.ok || !response.body) {
      throw publicError(await response.json().catch(() => null));
    }

    await consumeSseResponse(response, assistant);
  };

  const handleSseEvent = (eventText, assistant) => {
    const event: { name?: string; data?: string } = {};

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
      assistant.turnId = payload.turn?.id || assistant.turnId;
      setAssistantWorkflowProgress(
        assistant,
        payload.turn?.cancellation_requested === true
          ? "cancelling"
          : payload.turn?.workflow_progress || "understanding"
      );
    }

    if (event.name === "tool_call") {
      assistant.turnId = payload.turn?.id || assistant.turnId;
      setAssistantWorkflowProgress(
        assistant,
        payload.turn?.cancellation_requested === true
          ? "cancelling"
          : payload.turn?.workflow_progress || "checking_catalog"
      );
    }

    if (event.name === "workflow_progress") {
      assistant.turnId = payload.turn?.id || assistant.turnId;
      setAssistantWorkflowProgress(
        assistant,
        payload.turn?.cancellation_requested === true
          ? "cancelling"
          : payload.progress || payload.turn?.workflow_progress || DEFAULT_WORKFLOW_PHASE
      );
    }

    if (event.name === "cancelling") {
      assistant.turnId = payload.turn?.id || assistant.turnId;
      assistant.cancelRequested = true;
      clearWorkflowWaitTimers();
      setAssistantWorkflowProgress(assistant, "cancelling");
    }

    if (event.name === "delta") {
      assistant.pendingLabel = "";
      assistant.workflowTrail = [];
      assistant.content += payload.delta || "";
      render();
    }

    if (event.name === "completed") {
      clearWorkflowWaitTimers();
      assistant.turnId = payload.turn?.id || assistant.turnId;
      assistant.content =
        payload.assistant_response?.content_redacted || assistant.content || "Listo.";
      assistant.citations = citationsFromPayload(payload);
      assistant.presentation = presentationFromPayload(payload);
      assistant.inserted_at = payload.assistant_response?.inserted_at || assistant.inserted_at || nowIso();
      assistant.pendingLabel = "";
      assistant.workflowTrail = [];
      assistant.streaming = false;
      assistant.cancelRequested = false;
      assistant.cancelled = false;
      Object.assign(assistant, clearedRetryState());
      render();
    }

    if (event.name === "cancelled") {
      clearWorkflowWaitTimers();
      assistant.turnId = payload.turn?.id || assistant.turnId;
      assistant.content = payload.message || "Respuesta detenida.";
      assistant.citations = [];
      assistant.presentation = { mode: "none" };
      assistant.pendingLabel = "";
      assistant.workflowTrail = [];
      assistant.streaming = false;
      assistant.cancelRequested = false;
      assistant.cancelled = true;
      Object.assign(assistant, failedRetryState(assistant.turnId, null));
      state.streaming = false;
      state.abortController = null;
      setStatus("cancelled", "Respuesta detenida.");
    }

    if (event.name === "error") {
      clearWorkflowWaitTimers();
      assistant.cancelRequested = false;
      throw publicError(payload);
    }

    return event.name;
  };

  const loadConfig = async () => {
    if (state.preview && root.dataset.previewConfig) {
      applyConfig(JSON.parse(root.dataset.previewConfig));
      return;
    }

    const cached = readCachedConfig();
    if (cached) {
      applyConfig(cached);
    }

    const response = await fetch(
      apiUrl(`${apiBasePath()}/config?${scopeQuery()}`),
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
    const cached = readJson<{ config?: unknown; ts?: number }>(configStorageKey());
    if (!cached || !cached.config || Date.now() - Number(cached.ts || 0) > CONFIG_TTL_MS) {
      return null;
    }

    return cached.config;
  };

  const applyConfig = (config) => {
    state.config = withPreviewPrompts(config);
    if (config.enabled === false) {
      state.status = "disabled";
      state.statusText = "";
    } else {
      state.status = "ready";
      state.statusText = "";
    }
    render();
  };

  const messageFromParent = (event) =>
    event.source === window.parent && state.parentOrigin && event.origin === state.parentOrigin;

  const validInitMessage = (event, data) => {
    const incomingWidgetKind = normalizeWidgetKind(
      data?.widgetKind || (data?.organizationPublicId ? "organization" : "tenant")
    );

    if (
      event.source !== window.parent ||
      !data ||
      typeof data !== "object" ||
      data.type !== "aapv:init" ||
      incomingWidgetKind !== state.widgetKind ||
      data.tenantPublicId !== state.tenantPublicId ||
      (data.organizationPublicId || "") !== state.organizationPublicId ||
      (data.assistantPublicId || "") !== state.assistantPublicId ||
      typeof data.widgetToken !== "string" ||
      data.widgetToken.length === 0
    ) {
      return false;
    }

    if (!state.parentOrigin) {
      return true;
    }

    return event.origin === state.parentOrigin && data.widgetToken === state.widgetToken;
  };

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
      if (!state.sessionId && readStoredText(storageKey())) {
        state.restoringSession = true;
      }

      await loadConfig();
      await restoreSession();
    } catch (error) {
      if (!isRecoverableSnapshotError(error)) {
        setStatus("error", statusText(error));
      }
    }
  };

  window.addEventListener("message", async (event) => {
    const data = event.data || {};

    if (data.type === "aapv:open") {
      if (messageFromParent(event)) {
        openPanel();
      }
      return;
    }

    if (data.type === "aapv:close") {
      if (messageFromParent(event)) {
        closePanel();
      }
      return;
    }

    if (data.type === "aapv:viewport") {
      if (messageFromParent(event)) {
        const changed = applyViewport(data.viewport);
        if (changed) {
          render();
        }
      }
      return;
    }

    if (data.type === "aapv:page") {
      if (messageFromParent(event)) {
        await refreshFromParentPage(data);
      }
      return;
    }

    if (data.type === "aapv:visibility") {
      if (messageFromParent(event)) {
        const wasVisible = state.frameVisible;
        state.frameVisible = data.visible !== false;

        if (!wasVisible && state.frameVisible) {
          await refreshSessionSnapshot({ force: true }).catch(() => {
            // Durable recovery should not block the widget if the session refresh fails.
          });
        }
      }
      return;
    }

    if (data.type !== "aapv:init") {
      return;
    }

    if (!validInitMessage(event, data)) {
      return;
    }

    if (state.parentOrigin) {
      applyPageContext(data);
      return;
    }

    invalidateSessionRefresh();
    state.parentOrigin = event.origin;
    state.widgetToken = data.widgetToken || null;
    state.frameVisible = data.frameVisible !== false;
    applyPageContext(data);
    loadUiState();

    if (!state.preview && !state.widgetToken) {
      setStatus("error", "No se pudo inicializar el chat.");
      return;
    }

    try {
      if (!state.sessionId && readStoredText(storageKey())) {
        state.restoringSession = true;
      }

      await loadConfig();
      await restoreSession();
    } catch (error) {
      if (!isRecoverableSnapshotError(error)) {
        setStatus("error", statusText(error));
      }
    }
  });

  window.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && state.menuOpen) {
      state.menuOpen = false;
      render();
      return;
    }

    if (event.key === "Escape" && state.open) {
      closePanel();
    }
  });

  root.dataset.open = "false";
  applyViewport();
  root.innerHTML = `<div class="aapv-boot" role="status" aria-label="Preparando chat">${renderAssistantGlyph()}</div>`;
  window.parent.postMessage({ type: "aapv:ready" }, "*");
  postResize();

  if (state.preview) {
    loadUiState();
    loadConfig().catch((error) => {
      setStatus("error", statusText(error));
    });
  }
})();
