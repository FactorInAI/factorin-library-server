import { Controller } from "@hotwired/stimulus"

// License picker: a Ui::ListboxComponent of known licenses plus "Custom...",
// which reveals a text input. The listbox has no name; the hidden target is
// what the form submits, holding either the picked license or the typed one.
export default class extends Controller {
  static targets = ["hidden", "customContainer", "customInput"]

  // Called on listbox:select
  change(event) {
    if (event.detail.id === "__custom__") {
      this.customContainerTarget.classList.remove("hidden")
      this.customInputTarget.focus()
      this.hiddenTarget.value = this.customInputTarget.value
    } else {
      this.customContainerTarget.classList.add("hidden")
      this.hiddenTarget.value = event.detail.id
    }
  }

  customChanged() {
    this.hiddenTarget.value = this.customInputTarget.value
  }
}
