import { Controller } from "@hotwired/stimulus"

// A search box whose clear button clears the search: emptying the field (the
// browser's ×, or Escape) submits its form with no words, so the results go
// with the words instead of standing under an empty box.
//
//   <form data-controller="search-field">
//     <input type="search" name="q" data-action="search->search-field#cleared">
//   </form>
export default class extends Controller {
  cleared(event) {
    if (event.target.value === "") this.element.requestSubmit()
  }
}
