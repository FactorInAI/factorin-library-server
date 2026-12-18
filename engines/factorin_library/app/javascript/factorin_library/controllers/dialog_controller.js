import { Controller } from "@hotwired/stimulus"

// Opens/closes a native <dialog> as a modal interstitial (e.g. the
// "Create PR / Accept Edits" title prompt on the draft banner).
//
//   data-controller="dialog"
//   <button data-action="dialog#open">…</button>
//   <dialog data-dialog-target="dialog" data-action="click->dialog#backdrop">…</dialog>
//
// Give it an open-event value and it also answers dialog-opener buttons
// elsewhere on the page, which is how a dialog rendered once in the header is
// opened from a CTA in the page body:
//
//   data-dialog-open-event-value="settings:open"
export default class extends Controller {
  static targets = ["dialog"]
  static values = { openEvent: String }

  connect() {
    if (!this.hasOpenEventValue) return

    this.onOpenRequest = (request) => {
      // Answering cancels the event, which is how dialog-opener learns a dialog
      // was here and the link it is sitting on should not be followed.
      if (this.showDialog()) request.preventDefault()
    }
    window.addEventListener(this.openEventValue, this.onOpenRequest)
  }

  disconnect() {
    if (this.onOpenRequest) window.removeEventListener(this.openEventValue, this.onOpenRequest)
    // A dialog left open is cached open by Turbo and comes back as a modal over
    // whatever page the person navigated to.
    if (this.hasDialogTarget && this.dialogTarget.open) this.dialogTarget.close()
  }

  open(event) {
    event?.preventDefault()
    this.showDialog()
  }

  close(event) {
    event?.preventDefault()
    this.dialogTarget.close()
  }

  // Close when the backdrop (the dialog element itself) is clicked, not its content.
  backdrop(event) {
    if (event.target === this.dialogTarget) this.dialogTarget.close()
  }

  // True when there is a dialog here and it is now open. Focus the first field
  // so the user can type immediately.
  showDialog() {
    if (!this.hasDialogTarget) return false
    if (!this.dialogTarget.open) this.dialogTarget.showModal()

    const field = this.dialogTarget.querySelector("input, textarea")
    if (field) {
      field.focus()
      field.select?.()
    }
    return true
  }
}
