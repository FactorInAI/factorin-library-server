# frozen_string_literal: true

require "test_helper"

# The library's routes as a host draws them (FactorinLibrary::Routes), pinned:
# every helper name, the URL it makes and the action it reaches. These are the
# addresses a person bookmarks and a file links to, so none of them may change
# without this saying so.
class LibraryRoutesTest < ActionDispatch::IntegrationTest
  # name => [verb, path spec, controller#action]
  NAMED = {
    library_sidebar_nav: ["GET", "/:library_slug/sidebar_nav(.:format)", "file_browser#tree"],
    library_new_folder: ["GET", "/:library_slug/folders/new", "folders#new"],
    library_folders: ["POST", "/:library_slug/folders", "folders#create"],
    library_upload_folder: ["POST", "/:library_slug/folders/upload", "folders#upload"],
    library_move_folder: ["PATCH", "/:library_slug/folders/:id/move", "folders#move"],
    library_convert_folder: ["PATCH", "/:library_slug/folders/:id/convert", "folders#convert"],
    library_git_sync_folder: ["PATCH", "/:library_slug/folders/:id/git_sync", "folders#git_sync"],
    library_folder: ["DELETE", "/:library_slug/folders/:id", "folders#destroy"],
    library_rollback_content_item_version: ["POST",
      "/:library_slug/content_items/:content_item_id/versions/:version_number/rollback(.:format)",
      "content_item_versions#rollback"],
    library_diff_content_item_version: ["GET",
      "/:library_slug/content_items/:content_item_id/versions/:version_number/diff(.:format)",
      "content_item_versions#diff"],
    library_item: ["GET", "/:library_slug/*path", "library#show"],
    library_members: ["GET", "/libraries/:library_slug/members(.:format)", "members#index"],
    edit_library_member: ["GET", "/libraries/:library_slug/members/:id/edit(.:format)", "members#edit"],
    library_member: ["PATCH", "/libraries/:library_slug/members/:id(.:format)", "members#update"],
    new_library_invitation: ["GET", "/libraries/:library_slug/invitations/new(.:format)", "invitations#new"],
    library_invitations: ["POST", "/libraries/:library_slug/invitations(.:format)", "invitations#create"],
    edit_library_invitation: ["GET", "/libraries/:library_slug/invitations/:id/edit(.:format)", "invitations#edit"],
    library_invitation: ["PATCH", "/libraries/:library_slug/invitations/:id(.:format)", "invitations#update"],
    resend_library_invitation: ["POST", "/libraries/:library_slug/invitations/:id/resend(.:format)", "invitations#resend"],
    library_settings: ["GET", "/libraries/:library_slug/settings(.:format)", "library_settings#edit"],
    library_export: ["GET", "/libraries/:library_slug/export(.:format)", "library_settings#export"],
    library_switch: ["POST", "/libraries/:library_slug/switch(.:format)", "library_switches#create"],
    invitation: ["GET", "/invitations/:token(.:format)", "invitations#show"],
    sign_in_invitation: ["GET", "/invitations/:token/sign_in(.:format)", "invitations#sign_in"],
    accept_invitation: ["POST", "/invitations/:token/accept(.:format)", "invitations#accept"]
  }.freeze

  # In development and test Rails draws routes lazily, on the first URL helper
  # or request, and reading the route set directly triggers neither: depending on
  # what ran before them, these tests would read an empty table.
  setup { Rails.application.reload_routes_unless_loaded }

  def route_named(name) = Rails.application.routes.named_routes[name]

  def action_of(route) = "#{route.defaults[:controller]}##{route.defaults[:action]}"

  test "every named route keeps its verb, its path and its action" do
    NAMED.each do |name, (verb, spec, action)|
      route = route_named(name)

      assert route, "#{name} is not drawn"
      assert_equal [verb, spec, action], [route.verb, route.path.spec.to_s, action_of(route)], name.to_s
    end
  end

  test "the root is the library's own page, and making something posts to it" do
    root = route_named(:library_root)

    assert_equal ["GET", "library#index"], [root.verb, action_of(root)]
    assert_equal "/acme", library_root_path("acme")
    assert_equal "/acme?kind=note", library_root_path("acme", kind: "note")
    assert Rails.application.routes.routes.any? { |route|
      route.verb == "POST" && action_of(route) == "library#create" && route.path.spec.to_s.start_with?("/:library_slug")
    }, "POST /:library_slug is not drawn"
  end

  test "every other verb on a path reaches the dispatcher" do
    acts = Rails.application.routes.routes.select { action_of(it) == "library#act" }

    assert_equal ["/:library_slug/*path"], acts.map { it.path.spec.to_s }.uniq
    assert_equal %w[DELETE PATCH POST PUT], acts.map(&:verb).join("|").split("|").uniq.sort
  end

  test "a path keeps its slashes and its extension" do
    assert_equal "/acme/notes/Plan.md", library_item_path("acme", "notes/Plan.md")
    assert_equal "/acme/folders/7/move", library_move_folder_path("acme", 7)
    assert_equal "/acme/content_items/9/versions/2/diff", library_diff_content_item_version_path("acme", 9, 2)
  end
end
