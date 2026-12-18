import { Controller } from "@hotwired/stimulus"

// Removes a flagged requirement from the file on the next save: the button
// enables the hidden field that names it and hides the row.
//
//   <li data-controller="requirement-issue">
//     <input type="hidden" name="prompt[remove_requirements][]" value="…" disabled
//            data-requirement-issue-target="field">
//     <button type="button" data-action="requirement-issue#remove">×</button>
//   </li>
export default class extends Controller {
  static targets = ["field"]

  remove() {
    this.fieldTarget.disabled = false
    this.element.hidden = true
  }
}
