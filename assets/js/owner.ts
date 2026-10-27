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

  const button = event.submitter;
  if (!(button instanceof HTMLButtonElement) || !button.dataset.pendingLabel) return;

  form.setAttribute("aria-busy", "true");
  button.dataset.originalLabel = button.textContent || "";
  button.textContent = button.dataset.pendingLabel;
  button.disabled = true;
});

window.addEventListener("pageshow", () => {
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
