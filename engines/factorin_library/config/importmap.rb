# frozen_string_literal: true

# The library engine's import map. Each host draws it ahead of its own
# config/importmap.rb (FactorinLibrary::Engine, "factorin_library.importmap"),
# so a host that pins the same name gets its own pin. Nothing here points at a
# CDN: every package is a gem's or vendored in the engine's vendor/javascript,
# with its license beside it.

# The engine's own modules: the entry ("factorin_library"), its Stimulus
# application and controllers, the stream actions and the helpers they share.
# They live under factorin_library/, not controllers/, so a host's
# eagerLoadControllersFrom("controllers") never registers them a second time.
pin_all_from FactorinLibrary::Engine.root.join("app/javascript/factorin_library"), under: "factorin_library", to: "factorin_library"

# From gems
pin "@hotwired/turbo-rails", to: "turbo.min.js"
pin "@hotwired/stimulus", to: "stimulus.min.js"
pin "@hotwired/stimulus-loading", to: "stimulus-loading.js"
pin "@rails/actioncable", to: "actioncable.esm.js" if defined?(ActionCable)

# Positioning for tooltips and menus. Kept under factorin_library/vendor/ so
# a copy under the same names in a host's own vendor/javascript never stands
# in for the engine's.
pin "@floating-ui/dom", to: "factorin_library/vendor/@floating-ui--dom.js" # @1.8.0
pin "@floating-ui/core", to: "factorin_library/vendor/@floating-ui--core.js" # @1.8.0
pin "@floating-ui/utils", to: "factorin_library/vendor/@floating-ui--utils.js" # @0.2.12
pin "@floating-ui/utils/dom", to: "factorin_library/vendor/@floating-ui--utils--dom.js" # @0.2.12

# Drag to reorder and to move
pin "sortablejs", to: "sortablejs.js" # @1.15.3, modular/sortable.esm.js

# A library plate's video: the encoder's frames written into an MP4.
pin "mp4-muxer", to: "mp4muxer.js" # @5.2.2, build/mp4-muxer.mjs

# Version diffs. The package's UMD bundle wrapped as an ES module (the file's
# header says how); its stylesheet is vendor/stylesheets/diff2html.min.css.
pin "diff2html", to: "diff2html.js" # @3.4.48

# CodeMirror 6, vendored bundles (built by bin/vendor-codemirror from
# vendor/codemirror)
pin "codemirror-base", to: "codemirror-base.js"
pin "codemirror-langs", to: "codemirror-langs.js"
# Shared packages redirected to codemirror-base so both bundles use the same
# module instance (avoids the "multiple @codemirror/state" instanceof failure)
pin "@codemirror/state", to: "codemirror-base.js"
pin "@codemirror/view", to: "codemirror-base.js"
pin "@codemirror/language", to: "codemirror-base.js"
pin "@lezer/highlight", to: "codemirror-base.js"
pin "@lezer/common", to: "codemirror-base.js"
pin "@lezer/lr", to: "codemirror-base.js"
