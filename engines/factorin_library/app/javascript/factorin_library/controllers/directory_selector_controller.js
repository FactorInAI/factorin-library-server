import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"

// Generic directory selector for file forms.
// Behavior:
//   - Shows a listbox (Ui::ListboxComponent) of known/suggested directories
//     by default; the listbox has no name, the hidden target is what submits
//   - "New folder..." hides the listbox and shows a plain text input
//     styled identically to the filename input
//   - Typing a known directory value in the custom input snaps back to select mode
//   - Trailing "/" is added to the hidden field value automatically
//   - Real-time validation: letters, numbers, hyphens, underscores per segment
export default class extends Controller {
  static targets = ["selectContainer", "customContainer", "customInput", "hidden", "hint", "error"]

  connect() {
    // If the stored value isn't a known option, enter custom mode immediately
    if (this.isCustomValue(this.hiddenTarget.value)) {
      this.customInputTarget.value = this.hiddenTarget.value.replace(/\/$/, "")
      this.enterCustomMode()
    }
  }

  // Called on listbox:select from the directory listbox
  change(event) {
    const value = event.detail.id
    if (value === "__custom__") {
      this.enterCustomMode()
    } else {
      this.hiddenTarget.value = value
      this.clearError()
    }
  }

  // Called on every keystroke in the custom input
  customChanged() {
    const raw = this.customInputTarget.value
    const normalized = raw ? (raw.endsWith("/") ? raw : raw + "/") : ""

    // Snap back to the listbox if the typed value matches a known option
    if (this.knownValues().includes(normalized)) {
      this.listbox()?.selectById(normalized, { silent: true })
      this.hiddenTarget.value = normalized
      this.exitCustomMode()
      return
    }

    this.hiddenTarget.value = normalized
    this.validate(raw.replace(/\/$/, ""))
  }

  // ── Internal helpers ─────────────────────────────────────────────────────

  // The directory values the listbox offers, "New folder..." excluded.
  knownValues() {
    return Array.from(this.selectContainerTarget.querySelectorAll("[data-listbox-target='option']"))
      .map(li => li.dataset.id)
      .filter(id => id !== "__custom__")
  }

  listbox() {
    const el = this.selectContainerTarget.querySelector("[data-controller~='listbox']")
    return el ? this.application.getControllerForElementAndIdentifier(el, "listbox") : null
  }

  isCustomValue(val) {
    if (!val) return false
    return !this.knownValues().includes(val)
  }

  enterCustomMode() {
    this.selectContainerTarget.classList.add("hidden")
    this.customContainerTarget.classList.remove("hidden")
    this.customInputTarget.focus()
  }

  exitCustomMode() {
    this.customContainerTarget.classList.add("hidden")
    this.selectContainerTarget.classList.remove("hidden")
    this.clearError()
  }

  validate(dir) {
    if (!dir) { this.clearError(); return }
    for (const seg of dir.split("/")) {
      if (!/^[a-zA-Z0-9][a-zA-Z0-9\-_ ]*$/.test(seg)) {
        this.showError(t("directory_selector.special_characters"))
        return
      }
    }
    this.clearError()
  }

  showError(msg) {
    if (this.hasErrorTarget) {
      this.errorTarget.textContent = msg
      this.errorTarget.classList.remove("hidden")
    }
    if (this.hasHintTarget) this.hintTarget.classList.add("hidden")
    if (this.hasCustomInputTarget) {
      this.customInputTarget.classList.add("text-danger")
      this.customInputTarget.classList.remove("text-foreground")
    }
  }

  clearError() {
    if (this.hasErrorTarget) this.errorTarget.classList.add("hidden")
    if (this.hasHintTarget) this.hintTarget.classList.remove("hidden")
    if (this.hasCustomInputTarget) {
      this.customInputTarget.classList.remove("text-danger")
      this.customInputTarget.classList.add("text-foreground")
    }
  }
}
