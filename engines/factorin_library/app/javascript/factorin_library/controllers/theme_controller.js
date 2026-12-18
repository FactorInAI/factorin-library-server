import { Controller } from "@hotwired/stimulus"
import { readTheme, writeTheme } from "factorin_library/storage"

// Light, dark, or the system's: the `dark` class on <html>, and the choice
// kept in this browser under the plain `theme` key, the one the pre-paint
// script in <head> reads so the first paint already matches.
//
//   <body data-controller="theme">
//     <button aria-label="Toggle dark mode" data-action="click->theme#toggle">…</button>
//   </body>
//
// Actions: light, dark, system (follow the system's preference), toggle.
//
// The choice is the browser's and nothing is sent anywhere. When the person
// changes it, a `theme:change` event goes to window with {detail: {theme}}
// ("dark", "light", or "" for the system's), so a host that keeps it
// elsewhere as well may listen and save it.
//
// The stored choice wins over the preference value at connect. The storage
// value is accepted and ignored, for markup written when the choice could be
// saved on the server.
export default class extends Controller {
  static values = {
    preference: { type: String, default: "" },
    storage: { type: String, default: "browser" }
  }

  connect() {
    this.preferenceValue = readTheme()

    this.systemPreference = window.matchMedia("(prefers-color-scheme: dark)")
    this.systemChanged = () => this.apply()
    this.systemPreference.addEventListener("change", this.systemChanged)
  }

  disconnect() {
    this.systemPreference?.removeEventListener("change", this.systemChanged)
    this.systemPreference = null
  }

  // Applies the theme on every change of the value, the first included. It
  // saves nothing: only the person's own choice is saved.
  preferenceValueChanged() {
    this.apply()
  }

  light() {
    this.choose("light")
  }

  dark() {
    this.choose("dark")
  }

  system() {
    this.choose("")
  }

  toggle() {
    if (this.preferenceValue === "dark") {
      this.light()
    } else {
      this.dark()
    }
  }

  // private

  choose(theme) {
    this.preferenceValue = theme
    writeTheme(theme)
    window.dispatchEvent(new CustomEvent("theme:change", { detail: { theme } }))
  }

  apply() {
    const preference = this.preferenceValue
    const systemDark = window.matchMedia("(prefers-color-scheme: dark)").matches
    const dark = preference === "dark" || (preference === "" && systemDark)

    document.documentElement.classList.toggle("dark", dark)
  }
}
