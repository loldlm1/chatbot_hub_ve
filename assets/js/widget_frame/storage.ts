export const readJson = <T = unknown>(key: string): T | null => {
  try {
    const value = window.localStorage.getItem(key);
    return value ? (JSON.parse(value) as T) : null;
  } catch (_error) {
    return null;
  }
};

export const writeJson = (key: string, value: unknown): void => {
  try {
    window.localStorage.setItem(key, JSON.stringify(value));
  } catch (_error) {
    // Storage can be unavailable in strict privacy modes.
  }
};

export const readStoredText = (key: string): string | null => {
  try {
    return window.localStorage.getItem(key);
  } catch (_error) {
    return null;
  }
};

export const writeStoredText = (key: string, value: string): void => {
  try {
    window.localStorage.setItem(key, value);
  } catch (_error) {
    // Storage can be unavailable in strict privacy modes.
  }
};

export const removeStorage = (key: string): void => {
  try {
    window.localStorage.removeItem(key);
  } catch (_error) {
    // Storage can be unavailable in strict privacy modes.
  }
};
