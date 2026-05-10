(() => {
  const SCRIPT_ATTR = "data-chatbot-hub-ve-loader";
  const CONTAINER_ID = "chv-widget-iframe-container";
  const API_NAME = "ChatbotHubVeWidget";
  const DEFAULT_Z_INDEX = 2147483000;

  const script = document.currentScript;

  if (!script || script.dataset.loaded === "true") {
    return;
  }

  script.dataset.loaded = "true";
  script.setAttribute(SCRIPT_ATTR, "true");

  const tenantPublicId = (script.dataset.tenantPublicId || "").trim();
  const widgetToken = (script.dataset.widgetToken || "").trim();
  const hubOrigin = script.dataset.hubOrigin || new URL(script.src, window.location.href).origin;
  const framePath = script.dataset.framePath || "/widget/v1/frame";
  const zIndex = Number.parseInt(script.dataset.zIndex || "", 10) || DEFAULT_Z_INDEX;

  if (!tenantPublicId || !widgetToken) {
    return;
  }

  const previous = window[API_NAME];
  if (previous && typeof previous.destroy === "function") {
    previous.destroy();
  }

  const container = document.createElement("div");
  container.id = CONTAINER_ID;
  container.style.position = "fixed";
  container.style.right = "16px";
  container.style.bottom = "16px";
  container.style.width = "232px";
  container.style.height = "88px";
  container.style.border = "0";
  container.style.zIndex = String(zIndex);
  container.style.background = "transparent";
  container.style.colorScheme = "normal";

  const iframe = document.createElement("iframe");
  iframe.title = script.dataset.title || "Chat de soporte";
  iframe.src = `${hubOrigin}${framePath}?tenant_public_id=${encodeURIComponent(tenantPublicId)}`;
  iframe.allow = "clipboard-write";
  iframe.referrerPolicy = "no-referrer";
  iframe.style.width = "100%";
  iframe.style.height = "100%";
  iframe.style.border = "0";
  iframe.style.display = "block";
  iframe.style.background = "transparent";

  container.appendChild(iframe);
  document.body.appendChild(container);

  let currentPosition = "bottom_right";

  const applyFrameBox = (payload = {}) => {
    const isOpen = payload.open === true;
    currentPosition = payload.position || currentPosition;
    const margin = 16;
    const mobile = window.innerWidth <= 520;

    container.style.zIndex = String(payload.zIndex || zIndex);
    container.style.left = "auto";
    container.style.right = "auto";
    container.style.bottom = `${margin}px`;

    if (mobile && isOpen) {
      container.style.width = "100vw";
      container.style.height = "100dvh";
      container.style.left = "0";
      container.style.right = "0";
      container.style.bottom = "0";
      return;
    }

    if (currentPosition === "bottom_left") {
      container.style.left = `${margin}px`;
    } else {
      container.style.right = `${margin}px`;
    }

    if (isOpen) {
      const height = Math.min(680, Math.max(520, window.innerHeight - margin * 2));
      container.style.width = "396px";
      container.style.height = `${height}px`;
    } else {
      container.style.width = "232px";
      container.style.height = "88px";
    }
  };

  const postToFrame = (message) => {
    if (iframe.contentWindow) {
      iframe.contentWindow.postMessage(message, hubOrigin);
    }
  };

  const handleMessage = (event) => {
    if (event.origin !== hubOrigin || event.source !== iframe.contentWindow) {
      return;
    }

    const data = event.data || {};

    if (data.type === "chv:ready") {
      postToFrame({
        type: "chv:init",
        tenantPublicId,
        widgetToken,
        parentUrl: window.location.href,
        pageTitle: document.title || ""
      });
    }

    if (data.type === "chv:resize") {
      applyFrameBox(data);
    }
  };

  window.addEventListener("message", handleMessage);
  window.addEventListener("resize", () => applyFrameBox({ position: currentPosition }));

  window[API_NAME] = {
    open() {
      postToFrame({ type: "chv:open" });
    },
    close() {
      postToFrame({ type: "chv:close" });
    },
    destroy() {
      window.removeEventListener("message", handleMessage);
      container.remove();
      if (window[API_NAME] === this) {
        window[API_NAME] = null;
      }
    }
  };
})();
