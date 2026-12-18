import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"

// Dragging a file in from the desktop and dropping it on something.
//
// The other half of the app's drag story: droppable_controller moves rows that
// are already in the library, this one takes files that are not in it yet. Both
// draw the same outline (.drop-target-active / .drop-target-hover, defined once
// in components/drop_target.css) so a person learns it once.
//
// The green plus badge under the cursor is not ours — it is the operating
// system's copy affordance, and it appears because `over` sets
// dataTransfer.dropEffect to "copy". Saying nothing there gets a "move" cursor
// on some platforms and a no-entry sign on others.
//
// A drop stages the file into the zone's own <input type="file">, which is
// inside a form; it does not upload anything by itself. Whatever the form does
// on submit is what happens to the file, which keeps one Save meaning one
// version even when the person also renamed the file in the same visit.
//
// A dropped *directory* cannot be staged that way: a FileList cannot be built
// from directory entries, and a DataTransfer carries no paths. So when the
// browser can hand over entries (webkitGetAsEntry) and the zone has a
// directory input, the tree is walked and held as {file, path} pairs on the
// element (`fileDropEntries`), where upload_progress_controller reads them
// before it reads the inputs. That is the one place the staging contract
// bends, and only a zone that takes directories bends it.
//
// Targets:
//   input     — the file input the dropped file is handed to (required)
//   directory — the directory-only input, when the zone takes a directory
//   zone   — the element that takes the outline, when it is not this one. The
//            drop area is usually inset from the region that listens, so that
//            the outline reads as a target inside the panel rather than a
//            dashed border around it, and dropping in the margin still works.
//   idle   — shown until something is staged
//   staged — shown once something is (its text is replaced with the filename)
//
// Values:
//   multiple [Boolean] — accept more than one file per drop (default false)
export default class extends Controller {
  static targets = ["input", "zone", "directory", "idle", "staged"]
  static values = { multiple: Boolean }

  get zone() {
    return this.hasZoneTarget ? this.zoneTarget : this.element
  }

  connect() {
    // Depth counter, because dragenter/dragleave fire for every child the
    // cursor crosses — tracking a boolean makes the outline flicker over any
    // zone with content in it, and this one wraps a whole file preview.
    this.depth = 0

    // A drag that starts anywhere on the page lights every zone that takes
    // files, the way the file browser lights its folders. This is the hook the
    // library-wide "drop a file anywhere to add it" drop will use as well.
    this.onWindowDrag = (event) => {
      if (!this.carriesFiles(event)) return
      this.zone.classList.add("drop-target-active")
    }
    this.onWindowEnd = () => this.reset()

    window.addEventListener("dragover", this.onWindowDrag)
    window.addEventListener("drop", this.onWindowEnd)
    window.addEventListener("dragend", this.onWindowEnd)
  }

  disconnect() {
    window.removeEventListener("dragover", this.onWindowDrag)
    window.removeEventListener("drop", this.onWindowEnd)
    window.removeEventListener("dragend", this.onWindowEnd)
  }

  enter(event) {
    if (!this.carriesFiles(event)) return
    event.preventDefault()
    this.depth += 1
    this.zone.classList.add("drop-target-active", "drop-target-hover")
  }

  over(event) {
    if (!this.carriesFiles(event)) return
    // Both lines are load-bearing: without preventDefault the browser navigates
    // to the file instead of dropping it, and without dropEffect there is no
    // green plus.
    event.preventDefault()
    event.dataTransfer.dropEffect = "copy"
  }

  leave(event) {
    if (!this.carriesFiles(event)) return
    this.depth -= 1
    if (this.depth <= 0) this.zone.classList.remove("drop-target-hover")
  }

  drop(event) {
    if (!this.carriesFiles(event)) return
    event.preventDefault()
    this.reset()

    const items = Array.from(event.dataTransfer.items || [])
    const entries = items.map(item => item.webkitGetAsEntry?.()).filter(Boolean)
    if (this.hasDirectoryTarget && entries.some(e => e.isDirectory)) {
      this.walk(entries).then(pairs => this.holdEntries(pairs))
      return
    }

    const files = Array.from(event.dataTransfer.files)
    if (files.length === 0) return

    this.element.fileDropEntries = null
    const transfer = new DataTransfer()
    for (const file of this.multipleValue ? files : files.slice(0, 1)) {
      transfer.items.add(file)
    }
    this.inputTarget.files = transfer.files
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
    this.stage()
  }

  // Also fires for a file chosen through either input itself, so the pickers
  // and the drop say the same thing afterwards.
  stage(event) {
    const input = event?.target instanceof HTMLInputElement ? event.target : this.inputTarget
    const files = Array.from(input.files || [])
    if (files.length === 0) return

    // Choosing through an input supersedes whatever a drop left behind.
    this.element.fileDropEntries = null
    const picked = this.hasDirectoryTarget && input === this.directoryTarget
    this.showStaged(files, picked ? files.map(file => file.webkitRelativePath || file.name) : null)
  }

  // Dropped entries are held here rather than in an input. Both inputs are
  // cleared so the uploader does not send them twice.
  holdEntries(pairs) {
    if (pairs.length === 0) return
    this.element.fileDropEntries = pairs
    this.inputTarget.value = ""
    if (this.hasDirectoryTarget) this.directoryTarget.value = ""
    this.showStaged(pairs.map(p => p.file), pairs.map(p => p.path))
    this.inputTarget.dispatchEvent(new Event("change", { bubbles: true }))
  }

  // `paths` is given when the files came with directory structure — a walked
  // drop or the directory picker — and is what the summary counts folders by.
  showStaged(files, paths = null) {
    if (this.hasStagedTarget) {
      this.stagedTarget.textContent = paths
        ? this.describeTree(files, paths)
        : files.length > 1
          ? t("file_drop.files", { count: files.length })
          : t("file_drop.file_with_size", { name: files[0].name, size: this.humanSize(files[0].size) })
      this.stagedTarget.hidden = false
    }
    if (this.hasIdleTarget) this.idleTarget.hidden = true
  }

  // What was dropped, by what the person sees on their desktop: the top-level
  // folders, named when there is one, and the files loose beside them. The
  // picker always hands over one folder; a drop can be any mix.
  describeTree(files, paths) {
    const folders = new Set()
    let loose = 0
    for (const path of paths) {
      const slash = path.indexOf("/")
      if (slash === -1) loose += 1
      else folders.add(path.slice(0, slash))
    }
    const count = t("file_drop.files", { count: files.length })
    if (folders.size === 0) return count
    const where = folders.size === 1 ? [...folders][0] : t("file_drop.folders", { count: folders.size })
    return loose === 0
      ? t("file_drop.files_in", { files: count, where })
      : t("file_drop.files_in_with_loose", { files: count, where, loose })
  }

  // Every file under the dropped entries as {file, path}, path relative to
  // the drop. readEntries is batched by the browser and hands back at most a
  // hundred at a time — it has to be looped until it returns nothing, or a
  // large directory is silently truncated.
  async walk(entries, prefix = "") {
    const pairs = []
    for (const entry of entries) {
      if (entry.isFile) {
        const file = await new Promise((resolve, reject) => entry.file(resolve, reject))
        pairs.push({file, path: `${prefix}${entry.name}`})
      } else if (entry.isDirectory) {
        const reader = entry.createReader()
        const children = []
        for (;;) {
          const batch = await new Promise((resolve, reject) => reader.readEntries(resolve, reject))
          if (batch.length === 0) break
          children.push(...batch)
        }
        pairs.push(...await this.walk(children, `${prefix}${entry.name}/`))
      }
    }
    return pairs
  }

  reset() {
    this.depth = 0
    this.zone.classList.remove("drop-target-active", "drop-target-hover")
  }

  carriesFiles(event) {
    return Array.from(event.dataTransfer?.types || []).includes("Files")
  }

  humanSize(bytes) {
    const units = ["bytes", "kb", "mb", "gb"]
    let value = bytes
    let unit = 0
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024
      unit += 1
    }
    return t("file_drop.size", { value: unit === 0 ? value : value.toFixed(1), unit: t(`file_drop.units.${units[unit]}`) })
  }
}
