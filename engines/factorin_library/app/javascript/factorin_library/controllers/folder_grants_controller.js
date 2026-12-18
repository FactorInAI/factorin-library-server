import { Controller } from "@hotwired/stimulus"

// Adds and removes the rows of a folder-grants list: one folder and the role
// on it per row (members/_grant_fields). A new row is the template's
// copy with its NEW_ROW index made unique, so every row posts as its own
// `scope[grants][index]`; a removed row simply posts nothing.
//
//   <fieldset data-controller="folder-grants">
//     <ul data-folder-grants-target="list">
//       <li data-folder-grants-target="row">… <button data-action="folder-grants#remove">×</button></li>
//     </ul>
//     <template data-folder-grants-target="template"><li data-folder-grants-target="row">…</li></template>
//     <button type="button" data-action="folder-grants#add">Add folder</button>
//   </fieldset>
export default class extends Controller {
  static targets = ["list", "template", "row"]

  add() {
    const index = `${Date.now()}${this.rowTargets.length}`
    this.listTarget.insertAdjacentHTML("beforeend", this.templateTarget.innerHTML.replaceAll("NEW_ROW", index))
    this.listTarget.lastElementChild.querySelector("[data-listbox-target='trigger']")?.focus()
  }

  remove(event) {
    event.target.closest("[data-folder-grants-target='row']").remove()
  }
}
