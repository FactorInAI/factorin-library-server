import { Controller } from "@hotwired/stimulus"

// A panel that opens beside its trigger: a menu opened by a click, or details
// shown while the pointer is over them.
//
//   <div class="relative" data-controller="popover">
//     <button type="button" aria-haspopup="menu" aria-expanded="false"
//             data-popover-target="trigger" data-action="popover#toggle">Menu</button>
//     <div class="hidden" data-popover-target="content">…</div>
//   </div>
//
//   <div data-controller="popover" data-action="mouseenter->popover#show mouseleave->popover#hide">
//     <span>Hover for details</span>
//     <div class="hidden" data-popover-target="content">…</div>
//   </div>
//
// Targets:
//   content – the panel, shown and hidden with `hidden` (required)
//   trigger – the button that opens it, whose aria-expanded follows (optional)
//
// Actions: show, hide, toggle.
//
// While it is open, a click outside the controller's element closes it, and
// Escape closes it and puts focus back on the trigger. Escape is heard on the
// document, so it works when nothing inside has focus (Safari does not focus a
// button that is clicked).
export default class extends Controller {
  static targets = ["content", "trigger"]

  connect() {
    this.clickedOutside = (event) => {
      if (!this.element.contains(event.target)) this.hide()
    }
    this.keyPressed = (event) => {
      if (event.key === "Escape") this.escape()
    }
    this.syncExpanded()
  }

  disconnect() {
    this.stopListening()
  }

  show() {
    this.contentTarget.classList.remove("hidden")
    this.syncExpanded()
    this.startListening()
  }

  hide() {
    if (this.hasContentTarget) this.contentTarget.classList.add("hidden")
    this.syncExpanded()
    this.stopListening()
  }

  toggle() {
    if (this.isOpen) {
      this.hide()
    } else {
      this.show()
    }
  }

  // private

  get isOpen() {
    return this.hasContentTarget && !this.contentTarget.classList.contains("hidden")
  }

  escape() {
    if (!this.isOpen) return
    this.hide()
    if (this.hasTriggerTarget) this.triggerTarget.focus()
  }

  syncExpanded() {
    if (this.hasTriggerTarget) this.triggerTarget.setAttribute("aria-expanded", String(this.isOpen))
  }

  startListening() {
    if (this.listening) return
    document.addEventListener("click", this.clickedOutside)
    document.addEventListener("keydown", this.keyPressed)
    this.listening = true
  }

  stopListening() {
    if (!this.listening) return
    document.removeEventListener("click", this.clickedOutside)
    document.removeEventListener("keydown", this.keyPressed)
    this.listening = false
  }
}
