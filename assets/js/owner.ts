const password = document.querySelector<HTMLInputElement>("#owner-password");
const passwordToggle = document.querySelector<HTMLButtonElement>("[data-password-toggle]");

if (password && passwordToggle) {
  passwordToggle.hidden = false;
  passwordToggle.addEventListener("click", () => {
    const reveal = password.type === "password";
    password.type = reveal ? "text" : "password";
    passwordToggle.textContent = reveal ? "Hide" : "Show";
    passwordToggle.setAttribute("aria-label", reveal ? "Hide password" : "Show password");
  });
}

document.querySelector<HTMLElement>("[data-owner-error]")?.focus();

document.addEventListener("submit", (event: SubmitEvent) => {
  const form = event.target;
  if (!(form instanceof HTMLFormElement) || !form.matches("[data-owner-form]")) return;
  if (event.defaultPrevented) return;
  clearKeyHandoff();

  const button = event.submitter;
  if (!(button instanceof HTMLButtonElement) || !button.dataset.pendingLabel) return;

  form.setAttribute("aria-busy", "true");
  button.dataset.originalLabel = button.textContent || "";
  button.textContent = button.dataset.pendingLabel;
  button.disabled = true;
});

const keyWorkspace = document.querySelector<HTMLElement>("[data-key-workspace]");
const keyForm = keyWorkspace?.querySelector<HTMLFormElement>("[data-key-form]");
const handoff = keyWorkspace?.querySelector<HTMLElement>("[data-key-handoff]");
const keyToken = keyWorkspace?.querySelector<HTMLTextAreaElement>("[data-key-token]");
const keyError = keyWorkspace?.querySelector<HTMLElement>("[data-key-error]");
const keyCopyStatus = keyWorkspace?.querySelector<HTMLElement>("[data-key-copy-status]");
const keyProgress = keyWorkspace?.querySelector<HTMLElement>("[data-key-progress]");
const csrfToken = document.querySelector<HTMLMetaElement>('meta[name="csrf-token"]')?.content;
let keyPending = false;
let keyEpoch = 0;
let keyPageActive = true;
let keyRequest: AbortController | null = null;

function clearKeyHandoff(): void {
  if (keyToken) keyToken.value = "";
  if (handoff) handoff.hidden = true;
  if (keyCopyStatus) keyCopyStatus.textContent = "";
}

function refreshKeyList(): void {
  clearKeyHandoff();
  // A fragment-only navigation never fetches the updated list. Drop pagination
  // and force a new document even when already on this Setup URL.
  if (window.location.search) window.location.assign(`${window.location.pathname}#keys`);
  else {
    window.location.hash = "keys";
    window.location.reload();
  }
}

function updateKeyControls(): void {
  const disabled = keyWorkspace?.dataset.keyActive !== "true" || keyPending || handoff?.hidden === false;
  keyWorkspace?.querySelectorAll<HTMLFieldSetElement>("[data-key-controls]").forEach((control) => {
    control.disabled = disabled;
  });
  keyWorkspace?.querySelectorAll<HTMLButtonElement>("[data-key-action]").forEach((control) => {
    control.disabled = disabled;
  });
  if (keyPending) keyWorkspace?.setAttribute("aria-busy", "true");
  else keyWorkspace?.removeAttribute("aria-busy");
}

function showKeyError(message: string): void {
  if (!keyError) return;
  keyError.textContent = message;
  const refresh = document.createElement("a");
  refresh.href = `${window.location.pathname}#keys`;
  refresh.className = "owner-text-link";
  refresh.textContent = "Refresh key list";
  refresh.addEventListener("click", (event) => {
    event.preventDefault();
    refreshKeyList();
  });
  keyError.append(document.createElement("br"), refresh);
  keyError.hidden = false;
  keyError.focus();
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

async function keyMutation(path: string, payload: Record<string, string>, action: "create" | "rotate" | "revoke"): Promise<void> {
  if (!keyForm || !keyWorkspace || !csrfToken || keyPending || handoff?.hidden === false) return;
  if (keyWorkspace.dataset.keyActive !== "true") return;

  const base = new URL(keyForm.action);
  const target = new URL(path, window.location.origin);
  const suffix = target.pathname.slice(base.pathname.length);
  if (base.origin !== window.location.origin || target.origin !== base.origin ||
      !target.pathname.startsWith(base.pathname) || target.search || target.hash ||
      !(suffix === "" || /^\/[0-9]+\/(rotate|revoke)$/.test(suffix))) {
    showKeyError("This action is unavailable. Refresh the key list before continuing.");
    return;
  }

  const epoch = keyEpoch;
  keyPending = true;
  keyRequest = new AbortController();
  if (keyError) keyError.hidden = true;
  if (keyProgress) keyProgress.textContent = action === "create" ? "Creating key…" : action === "rotate" ? "Rotating key…" : "Revoking key…";
  updateKeyControls();
  try {
    const response = await fetch(target.href, {
      method: "POST",
      mode: "same-origin",
      credentials: "same-origin",
      redirect: "error",
      cache: "no-store",
      headers: { Accept: "application/json", "Content-Type": "application/json", "X-CSRF-Token": csrfToken },
      body: JSON.stringify(payload),
      signal: keyRequest.signal,
    });
    if (!keyPageActive || epoch !== keyEpoch) return;
    if (response.status === 401 || response.status === 403) {
      showKeyError("Your session or permission could not be verified. Sign in again before managing keys.");
      return;
    }
    if (response.status === 422 || response.status === 400) {
      showKeyError("The key action was rejected. Check the name, purpose and UTC expiry before taking another action.");
      return;
    }
    if (response.status !== (action === "revoke" ? 200 : 201)) throw new Error("Unconfirmed key action");
    const data: unknown = await response.json();
    if (!keyPageActive || epoch !== keyEpoch) return;
    if (!isRecord(data) || !isRecord(data.key)) throw new Error("Unconfirmed key action");

    if (action === "revoke") {
      if (data.key.status !== "revoked") throw new Error("Unconfirmed key action");
      refreshKeyList();
      return;
    }
    if (typeof data.raw_token !== "string" || data.raw_token.length === 0 || data.raw_token.length > 4096 || !keyToken || !handoff) {
      throw new Error("Unconfirmed key action");
    }
    keyToken.value = data.raw_token;
    handoff.hidden = false;
    keyWorkspace.querySelector<HTMLElement>("[data-key-handoff-title]")?.focus();
  } catch {
    if (keyPageActive && epoch === keyEpoch) {
      showKeyError(action === "revoke"
        ? "The revocation result could not be confirmed. Refresh the list to inspect this key’s status before taking another action."
        : "The result could not be confirmed. Refresh the list, revoke any key you do not intend to keep, then issue a new key. No action has been retried.");
    }
  } finally {
    if (epoch === keyEpoch) {
      keyPending = false;
      keyRequest = null;
      if (keyProgress) keyProgress.textContent = "";
      updateKeyControls();
    }
  }
}

if (keyWorkspace && keyForm && csrfToken) {
  keyForm.addEventListener("submit", (event) => {
    event.preventDefault();
    if (!keyForm.reportValidity()) return;
    const form = new FormData(keyForm);
    void keyMutation(keyForm.action, {
      name: String(form.get("name") || ""),
      purpose: String(form.get("purpose") || ""),
      expires_at: String(form.get("expires_at") || ""),
    }, "create");
  });

  keyWorkspace.querySelectorAll<HTMLButtonElement>("[data-key-action]").forEach((button) => {
    button.addEventListener("click", () => {
      const action = button.dataset.keyAction;
      if (action === "rotate" || action === "revoke") void keyMutation(button.dataset.keyUrl || "", {}, action);
    });
  });

  keyWorkspace.querySelectorAll<HTMLButtonElement>("[data-key-cancel]").forEach((button) => {
    button.addEventListener("click", () => {
      const confirmation = button.closest("details");
      if (!confirmation) return;
      confirmation.open = false;
      confirmation.querySelector("summary")?.focus();
    });
  });

  keyWorkspace.querySelector<HTMLButtonElement>("[data-key-copy]")?.addEventListener("click", async () => {
    if (!keyToken?.value || !keyCopyStatus) return;
    const epoch = keyEpoch;
    try {
      if (!navigator.clipboard) throw new Error("Clipboard unavailable");
      await navigator.clipboard.writeText(keyToken.value);
      if (!keyPageActive || epoch !== keyEpoch) return;
      keyCopyStatus.textContent = "Key copied. Store it in its intended private configuration.";
    } catch {
      if (!keyPageActive || epoch !== keyEpoch) return;
      keyToken.focus();
      keyToken.select();
      keyCopyStatus.textContent = "Copy the selected key manually. Clipboard access is unavailable.";
    }
  });

  keyWorkspace.querySelector<HTMLButtonElement>("[data-key-done]")?.addEventListener("click", () => {
    refreshKeyList();
  });

  const note = keyWorkspace.querySelector<HTMLElement>("[data-key-js-note]");
  if (note) {
    if (keyWorkspace.dataset.keyActive === "true") note.hidden = true;
    else note.textContent = "Key actions are unavailable while this store is inactive.";
  }
  updateKeyControls();
}

if (["#keys", "#origins"].includes(window.location.hash)) {
  const section = document.getElementById(window.location.hash.slice(1));
  if (section instanceof HTMLDetailsElement) section.open = true;
}

document.addEventListener("click", (event) => {
  if (event.target instanceof Element && event.target.closest("a[href]")) clearKeyHandoff();
});

window.addEventListener("pagehide", () => {
  keyPageActive = false;
  keyEpoch += 1;
  keyRequest?.abort();
  keyRequest = null;
  keyPending = false;
  if (keyProgress) keyProgress.textContent = "";
  clearKeyHandoff();
});

window.addEventListener("pageshow", () => {
  keyPageActive = true;
  clearKeyHandoff();
  updateKeyControls();
  document.querySelectorAll<HTMLFormElement>("[data-owner-form]").forEach((form) => {
    form.removeAttribute("aria-busy");
    form.querySelectorAll<HTMLButtonElement>("[data-original-label]").forEach((button) => {
      button.textContent = button.dataset.originalLabel || "";
      button.disabled = false;
      delete button.dataset.originalLabel;
    });
  });
});

export {};
