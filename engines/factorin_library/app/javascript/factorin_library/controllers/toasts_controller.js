import { Controller } from "@hotwired/stimulus"

// Ensures the #toasts container stays in the browser top layer so toasts
// appear above showModal() dialogs. Uses the Popover API (popover="manual")
// and a MutationObserver to show/hide as content comes and goes.
export default class extends Controller {
  connect() {
    if (!this.element.showPopover) return // Popover API not supported — fall back silently

    if (this.element.children.length > 0) this._show()

    this.observer = new MutationObserver(() => {
      if (this.element.children.length > 0) {
        this._show()
      } else {
        this._hide()
      }
    })
    this.observer.observe(this.element, { childList: true })
  }

  disconnect() {
    this.observer?.disconnect()
    this._hide()
  }

  _show() {
    if (this.element.matches(":popover-open")) {
      // Already in the top layer. A modal <dialog> opened AFTER us (showModal)
      // stacks above our popover and makes it inert — so its CTA can't be
      // clicked. When one is open, re-enter the top layer (hide → show) so the
      // toast is re-inserted after the dialog and becomes interactive again.
      // No modal open → nothing to do (calling showPopover() again would throw).
      if (document.querySelector("dialog:modal")) {
        this.element.hidePopover()
        this.element.showPopover()
      }
    } else {
      this.element.showPopover()
    }
  }

  _hide() {
    if (this.element.matches(":popover-open")) this.element.hidePopover()
  }
}
