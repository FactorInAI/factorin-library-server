# This server's rows in the engine's session menu (Layout::HeaderComponent):
# Access tokens for everyone signed in, and Server for its admin. They are one
# group, spaced as the menu spaces Sign out below them.
module LibraryServerHeader
  ROW = "block px-6 py-1.5 text-body-md text-foreground no-underline hover:bg-card"

  def before_render
    super
    return unless signed_in?

    with_session_menu_item do
      helpers.tag.div(class: "py-2") do
        helpers.safe_join([
          helpers.link_to(t("header.access_tokens"), helpers.main_app.access_tokens_path, class: ROW),
          (helpers.link_to(t("header.server"), helpers.main_app.server_path, class: ROW) if user.admin?)
        ].compact)
      end
    end
  end
end
