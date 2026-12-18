// CodeMirror base bundle entry point
// This gets built by bin/vendor-codemirror into the engine's vendor/javascript/codemirror-base.js
//
// Core packages are fully re-exported (export *) so codemirror-langs can mark them
// as --external and resolve them through the importmap. This ensures only one
// instance of @codemirror/state (and the lezer runtimes) is ever loaded, preventing
// the "Unrecognized extension value" instanceof failure.

export * from "@codemirror/state";
export * from "@codemirror/view";
export * from "@codemirror/language";
export * from "@lezer/highlight";
export * from "@lezer/common";
export * from "@lezer/lr";

// Higher-level packages used only by our own controllers (not depended on by lang packs)
export {
  defaultKeymap,
  history,
  historyKeymap,
  indentWithTab
} from "@codemirror/commands";

export {
  autocompletion,
  completionKeymap,
  closeBrackets,
  closeBracketsKeymap
} from "@codemirror/autocomplete";

export {
  searchKeymap,
  highlightSelectionMatches
} from "@codemirror/search";

export { markdown, markdownLanguage } from "@codemirror/lang-markdown";

export { oneDark } from "@codemirror/theme-one-dark";

// Live preview for markdown — every rule in vendor/codemirror/live_preview/.
export { livePreview } from "./live_preview/index.js";
