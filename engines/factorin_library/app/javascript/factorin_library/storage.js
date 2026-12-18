// Shared localStorage helper for user UI settings.
//
// All persisted UI state in this app lives under the `factorin:` namespace to avoid
// clashing with other apps on the domain. This module owns both the namespace prefix
// and the try/catch guard, so callers pass only the sub-key (e.g.
// "tabs:prompt-123" or "sidebar:width") and never touch localStorage directly.
//
// Every accessor degrades gracefully: a disabled or full store never throws, so a
// failed read returns the fallback and a failed write is a silent no-op.

const NAMESPACE = "factorin"

function fullKey(key) {
  return `${NAMESPACE}:${key}`
}

// Read a setting. Returns `fallback` (default null) when missing or unavailable.
export function readSetting(key, fallback = null) {
  try {
    const value = localStorage.getItem(fullKey(key))
    return value === null ? fallback : value
  } catch (e) {
    return fallback
  }
}

// Write a setting. Returns true on success, false if storage was unavailable/full.
export function writeSetting(key, value) {
  try {
    localStorage.setItem(fullKey(key), value)
    return true
  } catch (e) {
    return false
  }
}

// Remove a setting. Silent no-op when storage is unavailable.
export function removeSetting(key) {
  try {
    localStorage.removeItem(fullKey(key))
  } catch (e) {}
}

// List stored sub-keys (namespace stripped) optionally filtered by a sub-prefix.
// Useful for cleanup sweeps, e.g. settingKeys("sidebar:folder:").
export function settingKeys(subPrefix = "") {
  try {
    const prefix = fullKey(subPrefix)
    return Object.keys(localStorage)
      .filter(k => k.startsWith(prefix))
      .map(k => k.slice(NAMESPACE.length + 1))
  } catch (e) {
    return []
  }
}

// The one un-namespaced key: the theme.
//
// The dark/light preference is stored as plain `theme`, not `factorin:theme`,
// and read by the engine's factorin_library/_theme_script partial — an inline script
// in <head> that toggles the `dark` class before first paint, long before the
// import map and this module have loaded. That script cannot import anything,
// so the key it reads is fixed here and there and nowhere else. Every other
// reader and writer goes through these two functions; nothing else in
// app/javascript touches localStorage directly.
const THEME_KEY = "theme"

// Read the theme preference: "dark", "light", or "" for "follow the system".
export function readTheme() {
  try {
    return localStorage.getItem(THEME_KEY) ?? ""
  } catch (e) {
    return ""
  }
}

// Write the theme preference. Silent no-op when storage is unavailable.
export function writeTheme(value) {
  try {
    localStorage.setItem(THEME_KEY, value)
  } catch (e) {}
}
