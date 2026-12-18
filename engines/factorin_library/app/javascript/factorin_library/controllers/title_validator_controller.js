import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"

// Mirrors ContentItem::FORBIDDEN_NAME_CHARS = %r{[/\\:]}
export default class extends Controller {
  static targets = ["input", "error"]

  connect() {
    this.validate()
  }

  validate() {
    const value = this.inputTarget.value
    const error = this.getValidationError(value)
    if (error) {
      this.showError(error)
    } else {
      this.clearError()
    }
  }

  getValidationError(value) {
    if (!value || value.trim() === "") return null
    if (/[/\\:]/.test(value)) return t("title_validator.forbidden_characters")
    return null
  }

  showError(message) {
    if (this.hasErrorTarget) {
      this.errorTarget.textContent = message
      this.errorTarget.classList.remove("hidden")
    }
    this.inputTarget.setCustomValidity(message)
  }

  clearError() {
    if (this.hasErrorTarget) this.errorTarget.classList.add("hidden")
    this.inputTarget.setCustomValidity("")
  }
}
