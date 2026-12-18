// The words the engine's scripts write into a page, in the page's locale.
// They are the locale's `factorin_library.js` subtree
// (config/locales/factorin_library.js.en.yml), which the engine's <head>
// renders as JSON ahead of the import map (factorin_library/_head):
//
//   <script type="application/json" id="factorin-library-i18n">{"upload_progress":{…}}</script>
//
//   import { t } from "factorin_library/i18n"
//   t("upload_progress.preparing")                    // "Preparing…"
//   t("file_drop.files", { count: 3 })                // "3 files" (one/other, zero when given)
//   t("upload_progress.network_error", { name })      // %{name} replaced
//
// A key with no string answers with the key itself, so a missing string shows
// up on the page rather than throwing.

const ELEMENT_ID = "factorin-library-i18n"

let cachedElement = null
let cachedStrings = {}

function strings() {
  const element = document.getElementById(ELEMENT_ID)
  if (element !== cachedElement) {
    cachedElement = element
    try {
      cachedStrings = element ? JSON.parse(element.textContent) || {} : {}
    } catch {
      cachedStrings = {}
    }
  }
  return cachedStrings
}

function lookup(key) {
  return key.split(".").reduce((node, part) => (node && typeof node === "object" ? node[part] : undefined), strings())
}

function pluralize(entry, count) {
  if (count === 0 && typeof entry.zero === "string") return entry.zero
  return count === 1 ? entry.one : entry.other
}

// Whether the locale has a string (or a pluralized set) under `key`.
export function exists(key) {
  const entry = lookup(key)
  return typeof entry === "string" || (entry !== null && typeof entry === "object" && typeof entry.other === "string")
}

export function t(key, vars = {}) {
  let entry = lookup(key)
  if (entry && typeof entry === "object" && typeof vars.count === "number") entry = pluralize(entry, vars.count)
  if (typeof entry !== "string") return key

  return entry.replace(/%\{(\w+)\}/g, (match, name) => (name in vars ? String(vars[name]) : match))
}
