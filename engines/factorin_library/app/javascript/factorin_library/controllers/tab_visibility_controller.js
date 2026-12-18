import { Controller } from "@hotwired/stimulus"

// Hides/shows this element based on whether a specific tab index is active.
//
// content_tabs_controller owns the question of which tab is active (URL hash,
// then the saved setting, then 0) and announces its answer as a
// `content-tabs:changed` event on connect and on every change. This controller
// only listens; it does not work the answer out for itself. The event bubbles,
// so listen on the document — the element this sits on is usually outside the
// tabs element, up in the path bar.
//
// Usage:
//   <div data-controller="tab-visibility"
//        data-tab-visibility-tab-index-value="0"
//        data-action="content-tabs:changed@document->tab-visibility#update">
export default class extends Controller {
  static values = { tabIndex: { type: Number, default: 0 } }

  connect() {
    // If the tabs connected first, their announcement has already gone by.
    // Stimulus reflects a value into its data attribute, so the resolved index
    // is still readable there; if the tabs have not connected yet, the event
    // that follows will correct whatever this reads.
    const tabs = document.querySelector('[data-controller~="content-tabs"]')
    const current = tabs?.dataset.contentTabsIndexValue
    if (current !== undefined) this.apply(parseInt(current, 10))
  }

  update({ detail: { index } }) {
    this.apply(index)
  }

  apply(index) {
    this.element.classList.toggle("hidden", index !== this.tabIndexValue)
  }
}
