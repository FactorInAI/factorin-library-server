import { Controller } from "@hotwired/stimulus"

// Opens the browser's print dialog once the page has loaded. The page is
// already the thing to print, so this asks for nothing else.
//
//   <body data-controller="print">
export default class extends Controller {
  connect() {
    if (document.readyState === "complete") window.print()
    else window.addEventListener("load", () => window.print(), { once: true })
  }
}
