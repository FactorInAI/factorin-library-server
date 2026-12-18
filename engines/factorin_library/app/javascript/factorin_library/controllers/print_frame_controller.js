import { Controller } from "@hotwired/stimulus"

// Prints a link's page without opening it: the page loads in an invisible
// frame here, is printed from here, and the frame goes once the dialog
// closes. The link keeps print=1 for when this declines, on a modifier click
// and wherever a frame cannot print: its tab then prints itself
// (print_controller.js). The frame drops it, so that this side can listen for
// afterprint before the dialog opens.
//
//   <a href="/acct/note.md?mode=read&print=1" target="_blank"
//      data-controller="print-frame" data-action="print-frame#print">Print</a>
export default class extends Controller {
  disconnect() {
    this._remove()
  }

  print(event) {
    if (event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0) return
    // iOS Safari and the native apps print a frame unreliably, or not at all.
    if (window.matchMedia("(pointer: coarse)").matches || /Hotwire Native|Turbo Native/.test(navigator.userAgent)) return

    event.preventDefault()
    this._remove()

    // Laid out but unseen: a display:none frame can print blank.
    const frame = document.createElement("iframe")
    frame.setAttribute("aria-hidden", "true")
    frame.tabIndex = -1
    frame.style.cssText = "position:fixed;width:0;height:0;border:0;visibility:hidden"
    frame.addEventListener("load", () => {
      frame.contentWindow.addEventListener("afterprint", () => this._remove(), { once: true })
      frame.contentWindow.print()
    }, { once: true })
    const url = new URL(this.element.href)
    url.searchParams.delete("print")
    frame.src = url
    document.body.append(frame)
    this.frame = frame
  }

  _remove() {
    this.frame?.remove()
    this.frame = null
  }
}
