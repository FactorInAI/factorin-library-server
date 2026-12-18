import { Controller } from "@hotwired/stimulus"

// Navigates to a URL on connect, used where <script> tags can't run (Turbo frame responses).
// delay-value (ms): wait before navigating (default 0 = immediate).
// frame-value: set a specific turbo-frame's src instead of a full-page Turbo.visit.
export default class extends Controller {
  static values = { url: String, frame: String, delay: { type: Number, default: 0 } }

  connect() {
    if (!this.urlValue) return
    if (this.delayValue > 0) {
      this.timer = setTimeout(() => this.navigate(), this.delayValue)
    } else {
      this.navigate()
    }
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  navigate() {
    if (this.hasFrameValue) {
      const frame = document.getElementById(this.frameValue)
      if (frame) frame.src = this.urlValue
    } else {
      Turbo.visit(this.urlValue)
    }
  }
}
