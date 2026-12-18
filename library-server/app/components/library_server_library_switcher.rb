# This server's link in the engine's library switcher
# (Layout::LibrarySwitcherComponent): New library, where anybody signed in
# makes another (LibrariesController).
module LibraryServerLibrarySwitcher
  def before_render
    super
    with_footer_link do
      helpers.link_to(helpers.main_app.new_library_path,
        class: "flex items-center gap-2 px-4 py-1.5 text-body-md text-foreground no-underline hover:bg-card") do
        helpers.safe_join([render(Ui::IconComponent.new(:plus)), t("library_switcher.new_library")])
      end
    end
  end
end
