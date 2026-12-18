import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"

// Real-time filename validation for skill file names.
// Enforces: alphanumeric, hyphens, underscores, dots, must have extension.
//
// Usage:
//   <div data-controller="filename-validator">
//     <input data-filename-validator-target="input"
//            data-action="input->filename-validator#validate">
//     <p data-filename-validator-target="hint">...</p>
//     <p data-filename-validator-target="error">...</p>
//   </div>
export default class extends Controller {
  static targets = ["input", "hint", "error"]

  connect() {
    this.validate()
  }

  validate() {
    const value = this.inputTarget.value
    const error = this.getValidationError(value)

    if (error) {
      this.showError(error)
    } else {
      this.showHint()
    }
  }

  getValidationError(name) {
    if (!name || name.trim() === "") {
      return null // Empty is okay — handled by form-level required
    }

    if (name.length > 64) {
      return t("filename_validator.too_long")
    }

    if (/[^a-zA-Z0-9._-]/.test(name)) {
      return t("filename_validator.special_characters")
    }

    if (!/^[a-zA-Z0-9]/.test(name)) {
      return t("filename_validator.start")
    }

    if (name.includes("..")) {
      return t("filename_validator.consecutive_dots")
    }

    if (name.includes("--")) {
      return t("filename_validator.consecutive_hyphens")
    }

    if (!/\.[a-zA-Z0-9]+$/.test(name)) {
      return t("filename_validator.extension")
    }

    return null
  }

  showError(message) {
    if (this.hasHintTarget) this.hintTarget.classList.add("hidden")
    if (this.hasErrorTarget) {
      this.errorTarget.textContent = message
      this.errorTarget.classList.remove("hidden")
    }
    this.inputTarget.classList.add("text-danger")
    this.inputTarget.classList.remove("text-foreground", "text-foreground")
  }

  showHint() {
    if (this.hasHintTarget) this.hintTarget.classList.remove("hidden")
    if (this.hasErrorTarget) this.errorTarget.classList.add("hidden")
    this.inputTarget.classList.remove("text-danger")
    this.inputTarget.classList.add("text-foreground", "text-foreground")
  }
}
