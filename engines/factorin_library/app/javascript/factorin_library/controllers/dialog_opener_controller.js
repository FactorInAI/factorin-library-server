import { Controller } from "@hotwired/stimulus"

// Asks for a dialog that lives somewhere else on the page — the application
// header, normally — to open.
//
// A CTA in the page body is outside the dialog owner's element and cannot name
// it with a data-action. A window event crosses that gap without either side
// holding a reference to the other: the CTA does not care whether a dialog is
// there, and the dialog does not care who asked.
//
//   <a href="/settings"
//      data-controller="dialog-opener"
//      data-dialog-opener-event-value="settings:open"
//      data-action="dialog-opener#open">Settings</a>
//
// Always put it on a link to the page that holds the same thing, never a bare
// button. The event is cancelable, and a dialog that opens says so by calling
// preventDefault on it — which is what dispatchEvent reports back here. If
// nothing answers, the click is left alone and the link navigates. So a CTA on
// a page where the dialog is not rendered, or before Stimulus has loaded,
// still goes somewhere instead of doing nothing.
export default class extends Controller {
  static values = { event: String }

  open(event) {
    const request = new CustomEvent(this.eventValue, { cancelable: true })
    if (!window.dispatchEvent(request)) event.preventDefault()
  }
}
