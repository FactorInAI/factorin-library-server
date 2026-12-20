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
// it is refused rather than handed to the folder around it. It is lit as
// every drop zone is (drop_target.css), and as a moved row lights the tree:
// files dragged anywhere over the page light the root's zone and every
// folder that takes them blue, and the one under the pointer green. A row
// being moved carries no files, so this leaves that drag alone. What arrived is sent to the folder upload in
// batches (folder_upload.js); the tree is reloaded, since a member who reaches
// the library through grants has no live tree, and the page pane opens where
// it landed. Files the upload refused stay said at the foot of the tree.
//
// An empty library's tree draws a drop zone of its own at the root, whose
// file picker lands here too:
//
//   <input type="file" multiple data-action="change->tree-upload#choose">
export default class extends Controller {
  static targets = ["status"]
  static values = { url: String }

  connect() {
    this.over = this.over.bind(this)
    this.drop = this.drop.bind(this)
    this.end = () => this.#clear()
    window.addEventListener("dragover", this.over)
    window.addEventListener("drop", this.end)
    window.addEventListener("dragend", this.end)
    this.element.addEventListener("drop", this.drop)
  }

  disconnect() {
    window.removeEventListener("dragover", this.over)
    window.removeEventListener("drop", this.end)
    window.removeEventListener("dragend", this.end)
    this.element.removeEventListener("drop", this.drop)
    this.#clear()
  }

  // Every dragover on the page: the root's zone lights while files are
  // carried anywhere, and the tree takes them where the pointer is.
  over(event) {
    if (!this.#carriesFiles(event)) return
    this.#lightAll()
    // dragleave fires on every child crossed, and a drag that leaves the
    // window ends nothing, so the drag is over when dragover stops coming.
    clearTimeout(this.leaveTimer)
    this.leaveTimer = setTimeout(() => this.#clear(), 150)
    if (!this.element.contains(event.target)) {
      this.#highlight(null)
      return
    }

    // Without preventDefault the browser opens the file instead of dropping
    // it, and without dropEffect there is no copy cursor.
    event.preventDefault()
    event.dataTransfer.dropEffect = "copy"
    // A row's caret and name sit above its drop zone; for the drag the row
    // is the zone's (drop_target.css), as it is when a row is moved.
    document.body.classList.add("dragging-content")
    this.#highlight(this.#folderAt(event.target))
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

    try {
      await this.#upload(await walkEntries(entries), folder.dataset.uploadFolderId)
    } catch (err) {
      this.#say(err.message || t("upload_progress.failed"), { error: true })
    }
  }

  // Files picked in the empty tree's drop zone, into the library's root.
  async choose(event) {
    const input = event.target
    const files = Array.from(input.files || []).map((file) => ({ file, path: file.name }))
    input.value = ""
    try {
      await this.#upload(files, "")
    } catch (err) {
      this.#say(err.message || t("upload_progress.failed"), { error: true })
    }
  }

  async #upload(files, folderId) {
    if (files.length === 0) return
    this.#say(t("upload_progress.progress", { done: 0, total: files.length, percent: 0 }))
    const { landing, errors } = await uploadInBatches(this.urlValue, files, {
      fields: [["folder_id", folderId]],
      onProgress: ({ done, total, percent }) => this.#say(t("upload_progress.progress", { done, total, percent }))
    })
    this.#say(refusalMessage(errors), { error: true })
    document.getElementById("file_browser_nav")?.reload()
    if (landing) navigateToFrame("main_content", landing)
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

  // The box a folder that takes files is lit on (its row and children, as
  // droppable_controller draws it); a folder that takes none has none.
  #boxOf(folder) {
    return folder?.dataset.uploadFolderId === undefined ? null : folder.firstElementChild
  }

  // Every folder that takes files, the root first, lit blue once a drag
  // carrying files reaches the page.
  #lightAll() {
    if (this.lit) return
    this.lit = [...this.element.querySelectorAll(".file-browser-folder")].map((folder) => this.#boxOf(folder)).filter(Boolean)
    for (const box of this.lit) box.classList.add("drop-target-active")
  }

  // The folder under the pointer goes green, and back to blue when it is
  // left.
  #highlight(folder) {
    const box = this.#boxOf(folder)
    if (box === this.highlighted) return
    this.highlighted?.classList.remove("drop-target-hover")
    box?.classList.add("drop-target-active", "drop-target-hover")
    this.highlighted = box
  }

  #clear() {
    clearTimeout(this.leaveTimer)
    document.body.classList.remove("dragging-content")
    this.#highlight(null)
    for (const box of this.lit || []) box.classList.remove("drop-target-active")
    this.lit = null
  }

  #say(message, { error = false } = {}) {
    if (!this.hasStatusTarget) return
    this.statusTarget.hidden = !message
    this.statusTarget.textContent = message || ""
    this.statusTarget.classList.toggle("text-danger", error)
  }
}
