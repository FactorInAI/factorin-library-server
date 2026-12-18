import { Controller } from "@hotwired/stimulus"
import { loadingSpinnerHTML } from "factorin_library/templates/loading_spinner"
import { readSetting, writeSetting } from "factorin_library/storage"

// Minimal tabs controller for Pages::TabsComponent.
// Uses the same data-attribute API as tailwindcss-stimulus-components Tabs
// but with bounds checks to guard against partial-DOM timing issues.
//
// Mobile/desktop visibility is handled purely by CSS (hidden sm:flex / sm:hidden).
//
// Persistence:
// When a storageKey value is provided, the selected tab index is saved through
// factorin_library/storage and restored on page load.
//
// The resolved index is announced as a `content-tabs:changed` event (bubbling,
// with `detail.index`) on connect and on every change, so anything elsewhere on
// the page that depends on the active tab — tab_visibility_controller — listens
// for that rather than re-deriving the priority below.
export default class extends Controller {
  static targets = ["tab", "panel", "picker"]
  static values = {
    index: { type: Number, default: 0 },
    storageKey: { type: String, default: "" }
  }

  connect() {
    // Priority: URL hash > saved setting > default 0
    const hashIndex = this.readHashIndex()
    if (hashIndex !== null) {
      this.indexValue = hashIndex
    } else if (this.storageKeyValue) {
      const savedIndex = this.loadTabIndex()
      if (savedIndex !== null && savedIndex >= 0 && savedIndex < this.panelTargets.length) {
        this.indexValue = savedIndex
      }
    }
    this.showTab()

    this._onHashChange = () => {
      const idx = this.readHashIndex()
      if (idx !== null) this.indexValue = idx
    }
    window.addEventListener("hashchange", this._onHashChange)
  }

  change(event) {
    const isPicker = event.type === "listbox:select"
    if (isPicker) {
      this.indexValue = Number(event.detail.id)
    } else {
      const idx = this.tabTargets.indexOf(event.currentTarget)
      if (idx >= 0) this.indexValue = idx
    }
    history.replaceState(null, "", "#" + this.indexValue)
    this.saveTabIndex()

    // Desktop tab clicks trigger a ?refresh=1 Turbo navigation that replaces the
    // panel content — show a spinner while that loads. The mobile picker just
    // switches visibility with no navigation, so no spinner needed there.
    //
    // The panel is a flex column that already has the height its parent left it,
    // so the spinner fills it.
    if (!isPicker) {
      const panel = this.panelTargets[this.indexValue]
      if (panel) panel.innerHTML = loadingSpinnerHTML()
    }
  }

  indexValueChanged() {
    this.showTab()
  }

  showTab() {
    const tabs = this.tabTargets
    const panels = this.panelTargets
    const active = this.indexValue

    // Reflect the active tab in the mobile picker without it firing change back.
    // On first load this runs before the picker's own controller has connected
    // (Stimulus connects a parent before its descendants), so write the hidden
    // input instead and let the listbox adopt it when it does connect.
    const picker = this.pickerListbox()
    if (picker) {
      picker.selectById(active, { silent: true })
    } else if (this.hasPickerTarget) {
      const input = this.pickerTarget.querySelector("[data-listbox-target='input']")
      if (input) input.value = String(active)
    }

    panels.forEach((panel, i) => {
      const tab = tabs[i]
      const isActive = i === active

      panel.classList.toggle("hidden", !isActive)

      if (isActive) {
        (panel.querySelector(".overflow-y-auto") ?? panel).scrollTo({ top: 0, behavior: "smooth" })
      }

      if (tab) {
        tab.ariaSelected = isActive ? "true" : null
        isActive ? (tab.dataset.active = "true") : delete tab.dataset.active
      }
    })

    this.dispatch("changed", { detail: { index: active } })
  }

  // The Ui::ListboxComponent controller inside the mobile picker, once connected
  pickerListbox() {
    if (!this.hasPickerTarget) return null
    const el = this.pickerTarget.querySelector("[data-controller~='listbox']")
    return el ? this.application.getControllerForElementAndIdentifier(el, "listbox") : null
  }

  // Read tab index from the URL hash (e.g. #2 → 2). Returns null if absent or non-numeric.
  readHashIndex() {
    const hash = location.hash.slice(1)
    if (!/^\d+$/.test(hash)) return null
    const n = parseInt(hash, 10)
    return (n >= 0 && n < this.panelTargets.length) ? n : null
  }

  // Load the saved tab index
  loadTabIndex() {
    if (!this.storageKeyValue) return null
    const saved = readSetting(`tabs:${this.storageKeyValue}`)
    return saved !== null ? parseInt(saved, 10) : null
  }

  // Save the current tab index
  saveTabIndex() {
    if (!this.storageKeyValue) return
    writeSetting(`tabs:${this.storageKeyValue}`, this.indexValue.toString())
  }

  disconnect() {
    if (this._onHashChange) {
      window.removeEventListener("hashchange", this._onHashChange)
    }
  }
}
