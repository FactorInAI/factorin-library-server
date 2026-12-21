import { csrfToken } from "factorin_library/fetch_request"
import { t } from "factorin_library/i18n"

// A tree of files from the desktop, read and sent to the folder upload
// (FoldersController#upload), for every place that takes one: the New
// folder page's drop zone (file_drop_controller, upload_progress_controller)
// and the sidebar's tree (tree_upload_controller).

// Two parts per file plus a few hidden fields, under Rack's 128 per request.
export const FILES_PER_BATCH = 50

// The top-level entries a drop carries. Read in the drop handler itself:
// the browser hands entries over only while the event is being dispatched.
export function entriesOf(dataTransfer) {
  return Array.from(dataTransfer?.items || [])
    .map(item => item.webkitGetAsEntry?.())
    .filter(Boolean)
}

// Every file under `entries` as {file, path}, path relative to the drop: a
// dropped folder keeps its name as the first segment, and a loose file is its
// name alone. readEntries hands back at most a hundred at a time, so it is
// looped until it returns nothing, or a large folder is silently cut short.
export async function walkEntries(entries, prefix = "") {
  const pairs = []
  for (const entry of entries) {
    if (entry.isFile) {
      const file = await new Promise((resolve, reject) => entry.file(resolve, reject))
      pairs.push({ file, path: `${prefix}${entry.name}` })
    } else if (entry.isDirectory) {
      const reader = entry.createReader()
      const children = []
      for (;;) {
        const batch = await new Promise((resolve, reject) => reader.readEntries(resolve, reject))
        if (batch.length === 0) break
        children.push(...batch)
      }
      pairs.push(...await walkEntries(children, `${prefix}${entry.name}/`))
    }
  }
  return pairs
}

// Send {file, path} pairs to `url` in batches, each with `fields` (the
// destination and the like) beside it; the last batch says so, which is when
// the server sets its flash. `onProgress({done, total, percent})` follows the
// bytes. Resolves with {landing, errors}: the URL the server says to land on,
// and every file any batch refused, by path, since a batch answers only for
// its own. Rejects with an Error whose message a person can read.
export async function uploadInBatches(url, entries, { fields = [], onProgress = () => {} } = {}) {
  const batches = []
  for (let i = 0; i < entries.length; i += FILES_PER_BATCH) batches.push(entries.slice(i, i + FILES_PER_BATCH))

  const totalBytes = entries.reduce((n, { file }) => n + file.size, 0)
  let bytesBefore = 0
  let done = 0
  const report = (loadedInBatch) => {
    const sent = bytesBefore + loadedInBatch
    const percent = totalBytes > 0 ? Math.min(100, Math.round((sent / totalBytes) * 100)) : 100
    onProgress({ done, total: entries.length, percent })
  }

  let landing = null
  const errors = {}
  for (let b = 0; b < batches.length; b++) {
    const batch = batches[b]
    const formData = new FormData()
    for (const [name, value] of fields) formData.append(name, value)
    batch.forEach(({ file, path }, i) => {
      formData.append(`files[${i}][path]`, path)
      formData.append(`files[${i}][file]`, file, file.name)
      // When the file was last changed on disk, which the library keeps as
      // when it was written (FolderUploader.entries_from).
      if (file.lastModified) formData.append(`files[${i}][modified]`, String(file.lastModified))
    })
    if (b === batches.length - 1) formData.append("last_batch", "1")

    const data = await new Promise((resolve, reject) => {
      const xhr = new XMLHttpRequest()
      xhr.upload.addEventListener("progress", e => { if (e.lengthComputable) report(e.loaded) })
      xhr.addEventListener("load", () => {
        let d = {}
        try { d = JSON.parse(xhr.responseText) } catch {}
        if (xhr.status >= 400) reject(new Error(d.error || t("upload_progress.failed")))
        else resolve(d)
      })
      xhr.addEventListener("error", () => reject(new Error(t("upload_progress.failed_network"))))
      xhr.addEventListener("abort", () => reject(new Error(t("upload_progress.canceled"))))
      xhr.open("POST", url)
      xhr.setRequestHeader("Accept", "application/json")
      xhr.setRequestHeader("X-CSRF-Token", csrfToken())
      xhr.send(formData)
    })

    bytesBefore += batch.reduce((n, { file }) => n + file.size, 0)
    done += batch.length
    report(0)
    landing = data.url || landing
    Object.assign(errors, data.errors || {})
  }
  return { landing, errors }
}

// What a person reads about the files an upload refused: three by what the
// server said of each, led by the file's path where the message does not
// name it (one inside a folder is keyed by its path alone), and a count for
// the rest. Null when none was.
export function refusalMessage(errors) {
  const refusals = Object.entries(errors || {})
  if (refusals.length === 0) return null
  const shown = refusals.slice(0, 3).map(([path, message]) =>
    message.includes(path) ? message : t("upload_progress.refused", { path, message }))
  const more = refusals.length - shown.length
  return [...shown, ...(more > 0 ? [t("upload_progress.more", { count: more })] : [])].join(" ")
}
