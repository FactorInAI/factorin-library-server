import { Controller } from "@hotwired/stimulus"
import { request, ACCEPT_JSON } from "factorin_library/fetch_request"
import * as Diff2Html from "diff2html"
import { loadingSpinnerHTML } from "factorin_library/templates/loading_spinner"
import { t } from "factorin_library/i18n"

// Manages the resource viewer modal.
// The modal shell lives in the layout; this controller opens it with a loading
// spinner immediately when a "View" link is clicked, then
// lets Turbo replace the frame content once the resource page loads.
//
// Also handles diff rendering via fetchDiff(event), which fetches a unified
// diff from a JSON endpoint on demand and renders it into the modal.
export default class extends Controller {
  static targets = ["frame", "dialog"]

  connect() {
    // Synchronously close the dialog before Turbo snapshots the page for its cache.
    // The Modal controller's close() is async (waits for CSS animations), so it can't
    // be relied upon here — the snapshot is taken synchronously after the event.
    // Without this, a cached page with <dialog open> causes dialog.open to be true on
    // restoration, which then silently skips showModal() in beforeFetch.
    this._beforeCacheHandler = () => {
      if (this.hasDialogTarget && this.dialogTarget.open) this.dialogTarget.close()
    }
    document.addEventListener("turbo:before-cache", this._beforeCacheHandler)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this._beforeCacheHandler)
  }

  // Fired by turbo:before-fetch-request on the modal turbo-frame.
  // Resets the frame to a loading spinner and opens the dialog.
  beforeFetch(event) {
    // Ignore fetches from nested frames (e.g. snapshot_preview) — only react to
    // fetches on the modal frame itself.
    if (event.target !== this.frameTarget) return

    this.frameTarget.innerHTML = loadingSpinnerHTML('', t("resource_viewer.loading"))
    // If the dialog is already open it was opened via showModal() — _beforeCacheHandler
    // guarantees the cache snapshot is always taken with the dialog closed, so a true
    // dialog.open here means a live, properly-stacked modal. Skip close/showModal to
    // avoid the visible flash caused by briefly closing and reopening during navigation.
    if (!this.dialogTarget.open) this.dialogTarget.showModal()
  }

  // Fetches a unified diff from a JSON endpoint and renders it into the modal.
  // Usage: data-action="resource-viewer#fetchDiff" data-resource-viewer-diff-url-param="<url>"
  async fetchDiff(event) {
    event.preventDefault()
    const url = event.params.diffUrl
    if (!url) return

    this.frameTarget.innerHTML = loadingSpinnerHTML('', t("resource_viewer.loading_diff"))
    if (!this.dialogTarget.open) this.dialogTarget.showModal()

    try {
      const response = await request(url, { accept: ACCEPT_JSON })
      const data = await response.json()

      if (!data.diff) {
 this.frameTarget.innerHTML = `<div class="p-4 text-body-md text-muted-foreground">${t("resource_viewer.no_diff")}</div>`
        // The endpoint's own word for why, when it has one (a stored file
        // it could not read).
        if (data.unavailable) this.frameTarget.firstElementChild.textContent = data.unavailable
        return
      }

      // "auto" uses @media (prefers-color-scheme: dark) — the OS setting — but this
      // app's theme can be forced independently via the theme toggle (dark class on
      // <html>). Reading that class keeps diff2html in sync with all other dark: styles.
      const colorScheme = document.documentElement.classList.contains("dark") ? "dark" : "light"
      // A patch over several files needs the summary
      // header to be navigable; a single file's diff would only get a
      // one-row list restating the title above it.
      const fileCount = (data.diff.match(/^diff --git /gm) || []).length
      let html
      try {
        html = Diff2Html.html(data.diff, {
          drawFileList: fileCount > 1,
          matching: "lines",
          outputFormat: "side-by-side",
          colorScheme,
        })
      } catch {
        const escaped = data.diff.replace(/&/g, "&amp;").replace(/</g, "&lt;")
 html = `<pre class="text-body-sm overflow-auto p-4 bg-card rounded-sm">${escaped}</pre>`
      }
      this.frameTarget.innerHTML = `<div class="h-full w-full overflow-auto p-4 pt-10">${html}</div>`
    } catch (err) {
 this.frameTarget.innerHTML = `<div class="p-4 text-body-md text-danger">${t("resource_viewer.diff_failed", { message: err.message })}</div>`
    }
  }
}
