import { Controller } from "@hotwired/stimulus"
import { request, csrfToken, ACCEPT_JSON } from "factorin_library/fetch_request"
import { t } from "factorin_library/i18n"

// Uploads the files a New page's drop zone holds, with a progress bar.
//
//   <form data-controller="upload-progress" data-action="submit->upload-progress#submit"
//         data-upload-progress-max-file-size-value="26214400">…</form>
//
// A form with no presign URL posts its files straight to its own action. One
// with a presign URL sends the bytes to object storage first, never through
// the server:
//   1. POST presignUrl  → a presigned URL per file
//   2. PUT each file directly to storage (with XHR progress events)
//   3. POST uploadUrl (JSON) → the server checks each object landed and
//                              records it
//
// The size limit is the host's (FactorinLibrary.config), handed over as
// maxFileSize; a file over it is refused here, before anything is sent.
//
// With `directory` set, the form takes a whole directory: each file is sent
// beside the relative path it had on disk (Rack keeps only a filename's
// basename, so the path has to travel as its own part), in batches that stay
// under Rack's 128-part limit, and the page navigates once after the last. A
// handful of files chosen through the plain picker is the one-batch case.
export default class extends Controller {
  static targets = ["submit", "progress", "bar", "status", "error"]
  static values = { presignUrl: String, uploadUrl: String, directory: Boolean, maxFileSize: Number }

  // Two parts per file plus the form's own hidden fields, under Rack's 128.
  static FILES_PER_BATCH = 50

  async submit(event) {
    event.preventDefault()
    event.stopPropagation()

    // Every file input in the form: the drop zone has two when it takes a
    // directory as well as files, and a person may have used either.
    const fileInputs = Array.from(this.element.querySelectorAll("input[type=file]"))
    const fileInput = fileInputs[0]
    const dropped = this.#droppedEntries()
    const files = dropped ? dropped.map(e => e.file) : fileInputs.flatMap(i => Array.from(i.files || []))
    // Said here rather than by the input's own `required`: the drop zone's
    // input is sr-only, and a hidden required control makes the browser refuse
    // the submit silently instead of reporting anything a person can act on.
    if (files.length === 0) {
      this.#showError(t("upload_progress.no_files"))
      return
    }

    const maxSize = this.maxFileSizeValue || parseInt(fileInput?.dataset.maxFileSize, 10)
    if (maxSize) {
      const oversized = files.filter(f => f.size > maxSize)
      if (oversized.length > 0) {
        const maxMb = Math.round(maxSize / (1024 * 1024))
        this.#showError(t("upload_progress.too_large", { names: oversized.map(f => `"${f.name}"`).join(", "), size: maxMb }))
        return
      }
    }

    if (this.hasSubmitTarget) this.submitTarget.disabled = true
    if (this.hasErrorTarget) this.errorTarget.classList.add("hidden")

    const directory = this.element.querySelector("[name=directory]")?.value || ""
    const navigateFrame = this.element.querySelector("[name=navigate_frame]")?.value || ""

    if (this.directoryValue) {
      const entries = dropped || files.map(file => ({file, path: file.webkitRelativePath || file.name}))
      return this.#batchedSubmit(entries)
    }

    // Forms without a presign endpoint (note, prompt, attachment and skill-file
    // uploads) post straight to their Rails action — the bytes are small content
    // files, not LFS blobs, so they never need the S3 presign round-trip.
    if (!this.hasPresignUrlValue) {
      return this.#directSubmit()
    }

    try {
      // Step 1: get presigned URLs
      this.#setStatus(t("upload_progress.preparing"))
      const presignResp = await request(this.presignUrlValue, {
        method: "POST",
        accept: ACCEPT_JSON,
        json: {directory, files: files.map(f => ({name: f.name, size: f.size, type: f.type}))}
      })

      if (!presignResp.ok) {
        const data = await presignResp.json().catch(() => ({}))
        throw new Error(data.error || t("upload_progress.prepare_failed"))
      }

      const presignData = await presignResp.json()

      const uploads = presignData.uploads || []

      // Partition: files going directly to S3 vs. tiny inline files
      const s3Uploads = []
      const inlineUploads = []
      for (const file of files) {
        const slot = uploads.find(u => u.name === file.name)
        if (!slot) continue
        ;(slot.inline ? inlineUploads : s3Uploads).push({file, slot})
      }

      // Step 2 & 3: upload each file to S3, then compute its SHA256
      const totalBytes = s3Uploads.reduce((n, {file}) => n + file.size, 0)
      const loaded = new Map()
      let completedCount = 0

      const updateProgress = () => {
        const done = [...loaded.values()].reduce((a, b) => a + b, 0)
        const pct = totalBytes > 0 ? Math.round((done / totalBytes) * 100) : 100
        if (this.hasBarTarget) this.barTarget.style.width = `${pct}%`
        if (this.hasStatusTarget) this.statusTarget.textContent =
          t("upload_progress.progress", { done: completedCount, total: s3Uploads.length, percent: pct })
      }

      if (s3Uploads.length > 0) this.#showProgress()

      const confirmed = await Promise.all(s3Uploads.map(async ({file, slot}) => {
        // Upload to S3 (streams from disk via XHR, no full-file buffer needed)
        await new Promise((resolve, reject) => {
          const xhr = new XMLHttpRequest()
          xhr.upload.addEventListener("progress", e => {
            if (e.lengthComputable) { loaded.set(slot.s3_key, e.loaded); updateProgress() }
          })
          xhr.addEventListener("load", () => {
            if (xhr.status >= 200 && xhr.status < 300) {
              loaded.set(slot.s3_key, file.size); completedCount++; updateProgress(); resolve()
            } else {
              reject(new Error(t("upload_progress.storage_failed", { status: xhr.status, name: file.name })))
            }
          })
          xhr.addEventListener("error", () => reject(new Error(t("upload_progress.network_error", { name: file.name }))))
          xhr.open("PUT", slot.presigned_url)
          xhr.setRequestHeader("Content-Type", file.type || "application/octet-stream")
          xhr.send(file)
        })

        return {path: slot.path, s3_key: slot.s3_key, byte_size: file.size, content_type: file.type || null}
      }))

      // Encode tiny inline files as base64 to include in the confirmation POST
      const inlinePayload = await Promise.all(inlineUploads.map(async ({file, slot}) => {
        const buf = await file.arrayBuffer()
        const bytes = new Uint8Array(buf)
        let binary = ""
        for (let i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i])
        return {path: slot.path, content: btoa(binary), content_type: file.type || null}
      }))

      // Step 4: confirm to the server, which records what landed
      this.#setStatus(t("upload_progress.saving"))
      const confirmResp = await request(this.uploadUrlValue, {
        method: "POST",
        json: {navigate_frame: navigateFrame, files: confirmed, inline_files: inlinePayload}
      })

      if (confirmResp.status >= 400) {
        this.#resetUI()
        let message = t("upload_progress.failed")
        try { const d = JSON.parse(await confirmResp.text()); if (d.error) message = d.error } catch {}
        this.#showError(message)
        return
      }

      const data = await confirmResp.json()
      if (data.redirect_url) Turbo.visit(data.redirect_url)
      else window.location.reload()

    } catch (err) {
      this.#resetUI()
      this.#showError(err.message || t("upload_progress.failed"))
    }
  }

  // Multipart XHR submit to the form's own action, for forms that have no
  // presign endpoint (note, prompt, attachment and skill-file uploads).
  // Serializing the form directly preserves each form's own field names and any
  // hidden inputs.
  #directSubmit() {
    const form = this.element
    const formData = new FormData(form)

    const xhr = new XMLHttpRequest()
    xhr.upload.addEventListener("progress", e => {
      if (!e.lengthComputable) return
      const pct = Math.round((e.loaded / e.total) * 100)
      this.#showProgress()
      if (this.hasBarTarget) this.barTarget.style.width = `${pct}%`
      if (this.hasStatusTarget) this.statusTarget.textContent = `${pct}%`
    })
    xhr.addEventListener("load", () => {
      if (xhr.status >= 400) {
        this.#resetUI()
        let message = t("upload_progress.failed")
        try { const d = JSON.parse(xhr.responseText); if (d.error) message = d.error } catch {}
        this.#showError(message)
        return
      }
      const ct = xhr.getResponseHeader("Content-Type") || ""
      if (ct.includes("turbo-stream")) Turbo.renderStreamMessage(xhr.responseText)
      else if (xhr.responseURL) Turbo.visit(xhr.responseURL)
      else window.location.reload()
    })
    xhr.addEventListener("error", () => { this.#resetUI(); this.#showError(t("upload_progress.failed_network")) })
    xhr.addEventListener("abort", () => this.#resetUI())
    xhr.open("POST", form.action)
    xhr.setRequestHeader("Accept", "text/vnd.turbo-stream.html, text/html, application/xhtml+xml")
    xhr.send(formData)
  }

  // Entries a directory drop left with the zone (file_drop_controller walks the
  // dropped tree and holds {file, path} pairs, since a DataTransfer carries no
  // paths and a FileList cannot be built from entries). Null when nothing was
  // dropped, so the inputs are read instead.
  #droppedEntries() {
    const zone = this.element.querySelector("[data-controller~=file-drop]")
    const entries = zone?.fileDropEntries
    return entries && entries.length > 0 ? entries : null
  }

  // Send `entries` ({file, path}) to the form's action in batches. The hidden
  // fields the form carries (token, destination, frame) ride along with every
  // batch; the last one says so, which is when the server sets its flash.
  async #batchedSubmit(entries) {
    const form = this.element
    const size = this.constructor.FILES_PER_BATCH
    const batches = []
    for (let i = 0; i < entries.length; i += size) batches.push(entries.slice(i, i + size))

    const totalBytes = entries.reduce((n, {file}) => n + file.size, 0)
    let bytesBefore = 0
    let filesDone = 0

    const progress = (loadedInBatch) => {
      const done = bytesBefore + loadedInBatch
      const pct = totalBytes > 0 ? Math.min(100, Math.round((done / totalBytes) * 100)) : 100
      this.#showProgress()
      if (this.hasBarTarget) this.barTarget.style.width = `${pct}%`
      if (this.hasStatusTarget) this.statusTarget.textContent =
        t("upload_progress.progress", { done: filesDone, total: entries.length, percent: pct })
    }

    let finalUrl = null
    try {
      for (let b = 0; b < batches.length; b++) {
        const batch = batches[b]
        const formData = new FormData()
        for (const [name, value] of new FormData(form).entries()) {
          if (!(value instanceof File)) formData.append(name, value)
        }
        batch.forEach(({file, path}, i) => {
          formData.append(`files[${i}][path]`, path)
          formData.append(`files[${i}][file]`, file, file.name)
        })
        if (b === batches.length - 1) formData.append("last_batch", "1")

        const data = await new Promise((resolve, reject) => {
          const xhr = new XMLHttpRequest()
          xhr.upload.addEventListener("progress", e => { if (e.lengthComputable) progress(e.loaded) })
          xhr.addEventListener("load", () => {
            let d = {}
            try { d = JSON.parse(xhr.responseText) } catch {}
            if (xhr.status >= 400) reject(new Error(d.error || t("upload_progress.failed")))
            else resolve(d)
          })
          xhr.addEventListener("error", () => reject(new Error(t("upload_progress.failed_network"))))
          xhr.addEventListener("abort", () => reject(new Error(t("upload_progress.canceled"))))
          xhr.open("POST", form.action)
          xhr.setRequestHeader("Accept", "application/json")
          xhr.setRequestHeader("X-CSRF-Token", csrfToken())
          xhr.send(formData)
        })

        bytesBefore += batch.reduce((n, {file}) => n + file.size, 0)
        filesDone += batch.length
        progress(0)
        finalUrl = data.url || finalUrl
      }

      if (finalUrl) Turbo.visit(finalUrl)
      else window.location.reload()
    } catch (err) {
      this.#resetUI()
      this.#showError(err.message || t("upload_progress.failed"))
    }
  }

  #showProgress() {
    if (this.hasProgressTarget) this.progressTarget.classList.remove("hidden")
  }

  #setStatus(text) {
    if (this.hasProgressTarget) this.progressTarget.classList.remove("hidden")
    if (this.hasStatusTarget) this.statusTarget.textContent = text
  }

  #resetUI() {
    if (this.hasSubmitTarget) this.submitTarget.disabled = false
    if (this.hasProgressTarget) this.progressTarget.classList.add("hidden")
    if (this.hasBarTarget) this.barTarget.style.width = "0%"
    if (this.hasStatusTarget) this.statusTarget.textContent = ""
  }

  #showError(message) {
    if (this.hasErrorTarget) {
      this.errorTarget.textContent = message
      this.errorTarget.classList.remove("hidden")
    }
  }
}
