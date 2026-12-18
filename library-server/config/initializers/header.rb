# What this server adds to the engine's header: the session menu's rows
# (LibraryServerHeader), a person's access tokens and the server's settings
# for its admin, and the switcher's New library (LibraryServerLibrarySwitcher).
# Run on every load of the engine's classes, so a reload is picked up.
ActiveSupport.on_load(:layout_header_component) { prepend LibraryServerHeader }
ActiveSupport.on_load(:layout_library_switcher_component) { prepend LibraryServerLibrarySwitcher }
