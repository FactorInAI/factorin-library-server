import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"
import { entriesOf, walkEntries, uploadInBatches, refusalMessage } from "factorin_library/folder_upload"
import { navigateToFrame } from "factorin_library/turbo_streams"

// Files and folders dragged in from the desktop and dropped on the sidebar's
// tree, any mix of them in one drop: on a folder they land in it, and
// anywhere else in the tree at the library's root. Folders keep their shape.
//
//   <div data-controller="tree-upload"
//        data-tree-upload-url-value="/my-library/folders/upload">
//     …the tree…
//     <p data-tree-upload-target="status" hidden></p>
//   </div>
//
// Where a drop lands is the nearest folder under the pointer, else the root:
// each folder that takes files names the folder they go into
// (data-upload-folder-id, "" for the root), a skill's as much as any. A
// folder that names none (a mirror, a passage) takes nothing, and a drop on
// it is refused rather than handed to the folder around it. The outline a
// moved row draws marks it (drop_target.css). A row being moved carries no files, so
// this leaves that drag alone. What arrived is sent to the folder upload in
// batches (folder_upload.js); the tree is reloaded, since a member who reaches
// the library through grants has no live tree, and the page pane opens where
// it landed. Files the upload refused stay said at the foot of the tree.
export default class extends Controller {
  static targets = ["status"]
  static values = { url: String }

  connect() {
    this.over = this.over.bind(this)
    this.drop = this.drop.bind(this)
    this.element.addEventListener("dragover", this.over)
    this.element.addEventListener("drop", this.drop)
  }

  disconnect() {
    this.element.removeEventListener("dragover", this.over)
    this.element.removeEventListener("drop", this.drop)
    this.#clear()
  }

  over(event) {
    if (!this.#carriesFiles(event)) return
    // Without preventDefault the browser opens the file instead of dropping
    // it, and without dropEffect there is no copy cursor.
    event.preventDefault()
    event.dataTransfer.dropEffect = "copy"
    // A row's caret and name sit above its drop zone; for the drag the row
    // is the zone's (drop_target.css), as it is when a row is moved.
    document.body.classList.add("dragging-content")
    this.#highlight(this.#folderAt(event.target))
    // dragleave fires on every child crossed, so the drag is over when
    // dragover stops coming.
    clearTimeout(this.leaveTimer)
    this.leaveTimer = setTimeout(() => this.#clear(), 150)
  }

  async drop(event) {
    if (!this.#carriesFiles(event)) return
    event.preventDefault()
    const folder = this.#folderAt(event.target)
    const entries = entriesOf(event.dataTransfer)
    this.#clear()
    if (!folder || entries.length === 0) return
    if (folder.dataset.uploadFolderId === undefined) {
      this.#say(t("tree_upload.refused"), { error: true })
      return
    }

    const folderId = folder.dataset.uploadFolderId
    try {
      const files = await walkEntries(entries)
      if (files.length === 0) return
      this.#say(t("upload_progress.progress", { done: 0, total: files.length, percent: 0 }))
      const { landing, errors } = await uploadInBatches(this.urlValue, files, {
        fields: [["folder_id", folderId]],
        onProgress: ({ done, total, percent }) => this.#say(t("upload_progress.progress", { done, total, percent }))
      })
      const refused = refusalMessage(errors)
      this.#say(refused, { error: true })
      document.getElementById("file_browser_nav")?.reload()
      if (landing) navigateToFrame("main_content", landing)
    } catch (err) {
      this.#say(err.message || t("upload_progress.failed"), { error: true })
    }
  }

  #carriesFiles(event) {
    return Array.from(event.dataTransfer?.types || []).includes("Files")
  }

  // The nearest folder holding the target, else the root (the tree's first).
  #folderAt(target) {
    const folder = target instanceof Element ? target.closest(".file-browser-folder") : null
    if (folder && this.element.contains(folder)) return folder
    return this.element.querySelector(".file-browser-folder")
  }

  // A folder that takes files wears the outline on its row and children,
  // as droppable_controller draws it; one that takes none wears nothing.
  #highlight(folder) {
    const box = folder?.dataset.uploadFolderId === undefined ? null : folder.firstElementChild
    if (box === this.highlighted) return
    this.highlighted?.classList.remove("drop-target-active", "drop-target-hover")
    box?.classList.add("drop-target-active", "drop-target-hover")
    this.highlighted = box
  }

  #clear() {
    clearTimeout(this.leaveTimer)
    document.body.classList.remove("dragging-content")
    this.#highlight(null)
  }

  #say(message, { error = false } = {}) {
    if (!this.hasStatusTarget) return
    this.statusTarget.hidden = !message
    this.statusTarget.textContent = message || ""
    this.statusTarget.classList.toggle("text-danger", error)
  }
}
