// CodeMirror language bundle entry point
// This gets built by bin/vendor-codemirror into the engine's vendor/javascript/codemirror-langs.js
// Languages for file preview syntax highlighting

// Official CM6 language packages
export { javascript } from "@codemirror/lang-javascript";
export { python } from "@codemirror/lang-python";
export { html } from "@codemirror/lang-html";
export { css } from "@codemirror/lang-css";
export { json } from "@codemirror/lang-json";
export { xml } from "@codemirror/lang-xml";
export { sql } from "@codemirror/lang-sql";
export { rust } from "@codemirror/lang-rust";
export { cpp } from "@codemirror/lang-cpp";
export { java } from "@codemirror/lang-java";
export { php } from "@codemirror/lang-php";
export { go } from "@codemirror/lang-go";
export { yaml } from "@codemirror/lang-yaml";
export { markdown } from "@codemirror/lang-markdown";

// Legacy-mode wrappers for languages without a native CM6 package
import { StreamLanguage } from "@codemirror/language";
import { ruby as rubyLegacy } from "@codemirror/legacy-modes/mode/ruby";
import { shell } from "@codemirror/legacy-modes/mode/shell";
import { swift as swiftLegacy } from "@codemirror/legacy-modes/mode/swift";
import { dockerFile } from "@codemirror/legacy-modes/mode/dockerfile";

export const ruby = () => StreamLanguage.define(rubyLegacy);
export const bash = () => StreamLanguage.define(shell);
export const swift = () => StreamLanguage.define(swiftLegacy);
export const docker = () => StreamLanguage.define(dockerFile);
