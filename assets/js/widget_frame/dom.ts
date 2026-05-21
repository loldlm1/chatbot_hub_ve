export const safeText = (value: unknown): string => {
  const span = document.createElement("span");
  span.textContent = value == null ? "" : String(value);
  return span.innerHTML;
};

export const safeUrl = (value: unknown): string | null => {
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
