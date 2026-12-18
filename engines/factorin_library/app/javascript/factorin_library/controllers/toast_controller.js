import { Controller } from "@hotwired/stimulus"

// One toast: it goes away when dismissed, or on its own after a while.
//
//   <aside class="toast" role="alert"
//          data-controller="toast" data-toast-dismiss-after-value="2000">
//     …
//     <button type="button" data-action="toast#dismiss" aria-label="Dismiss">×</button>
//   </aside>
//
// Values:
//   dismissAfter – milliseconds until it dismisses itself; absent or 0, it
//                  stays until a person dismisses it
//
// Dismissing fades it out, then removes it from the page.
const FADE_MILLISECONDS = 150

export default class extends Controller {
  static values = { dismissAfter: Number }

  connect() {
    if (this.dismissAfterValue > 0) {
      this.dismissTimer = setTimeout(() => this.dismiss(), this.dismissAfterValue)
    }
  }

  disconnect() {
    clearTimeout(this.dismissTimer)
    clearTimeout(this.removeTimer)
    this.dismissTimer = this.removeTimer = null
  }

  dismiss() {
    clearTimeout(this.dismissTimer)
    if (this.removeTimer) return

    this.element.classList.add("transition-opacity", "duration-150", "opacity-0")
    this.removeTimer = setTimeout(() => this.element.remove(), FADE_MILLISECONDS)
  }
}
