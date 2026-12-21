# frozen_string_literal: true

require "test_helper"

# The library's own page (LibraryRootController, at /:library_slug): its
# name, its actions and its activity, for members only.
class LibraryRootControllerTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Root Orchard", owner: @owner)
  end

  # What is in the library is the tree's to show; the page is the library's
  # name and what happened in it (LibraryActivityPageTest).
  test "the page is the library's name and its activity, with no list of each kind" do
    create_note!(library: @library, name: "Plan.md")
    sign_in @owner
    get library_root_path(@library.slug)

    assert_response :success
    assert_select "h1", text: "Root Orchard"
    assert_select "h2#library_activity_heading", text: "Activity"
    assert_select "#library", count: 0
    assert_select "a[href=?]", library_root_path(@library.slug, kind: "note"), count: 0
  end

  # The library's own actions stand where every other page's do: Edit, and
  # the Options menu holding the export and Visualize. Edit and the export
  # are an admin's.
  test "an admin edits the library and finds its export and Visualize in Options" do
    sign_in @owner
    get library_root_path(@library.slug)
    assert_response :success

    assert_select "h1 + div a[href='#{library_settings_path(@library.slug)}']", text: "Edit"
    assert_select "h1 + div [data-controller='content-item-options']" do
      assert_select "button", text: /Options/
      assert_select "a[href='#{library_export_path(@library.slug)}']", text: /Export library ZIP/
      assert_select "a[href='#{library_root_path(@library.slug, mode: :visualize)}']", text: /Visualize/
    end
    assert_select "[data-clipboard-text]", count: 0
    assert_select "h2", text: "Library settings", count: 0
  end

  test "a member who is not an admin visualizes the library, and neither edits nor exports it" do
    member = create_user!("member")
    add_member!(@library, member, role: "viewer")
    sign_in member

    get library_root_path(@library.slug)
    assert_response :success
    assert_select "a[href='#{library_root_path(@library.slug, mode: :visualize)}']", text: /Visualize/
    assert_not_includes response.body, library_export_path(@library.slug)
    assert_not_includes response.body, library_settings_path(@library.slug)
  end

  # A picture or an export of the library is of the whole library, which a
  # custom member's grants do not reach.
  test "a custom member gets no Options menu" do
    person = create_user!("custom")
    grant!(person, create_folder!(library: @library, name: "Shared"))
    sign_in person

    get library_root_path(@library.slug)
    assert_response :success
    assert_select "[data-controller='content-item-options']", count: 0
    assert_not_includes response.body, "mode=visualize"
  end

  test "a custom member's sidebar is the granted subtree and nothing beside it" do
    granted = create_folder!(library: @library, name: "Shared")
    create_folder!(library: @library, name: "Private")
    person = create_user!("custom")
    grant!(person, granted)
    sign_in person
    get library_sidebar_nav_path(@library.slug)

    assert_response :success
    assert_includes response.body, "Shared"
    assert_not_includes response.body, "Private"
  end

  # An empty library's tree offers the drop it already takes, drawn as the
  # New page draws its own, to whoever may add files.
  test "an empty library's tree draws a drop zone at its root" do
    sign_in @owner
    get library_sidebar_nav_path(@library.slug)

    assert_select ".file-browser-root-zone.drop-target-standing input[type=file][data-action='change->tree-upload#choose']"
  end

  test "a tree with something in it, or a reader who adds nothing, has none" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    sign_in viewer
    get library_sidebar_nav_path(@library.slug)
    assert_select ".drop-target-standing", count: 0

    create_note!(library: @library, name: "Plan.md")
    sign_in @owner
    get library_sidebar_nav_path(@library.slug)
    assert_select ".drop-target-standing", count: 0
  end

  test "somebody who reaches nothing has no sidebar" do
    sign_in create_user!("stranger")
    get library_sidebar_nav_path(@library.slug)

    assert_response :not_found
  end

  # Nothing is public: a visitor is sent to sign in, and somebody signed in
  # who is not a member is told there is nothing here, as for a slug that
  # names no library at all.
  test "a visitor is sent to sign in" do
    get library_root_path(@library.slug)

    assert_response :redirect
    assert_equal sign_in_page_path, URI(response.location).path
  end

  test "a signed-in non-member gets a 404" do
    sign_in create_user!("stranger")
    get library_root_path(@library.slug)

    assert_response :not_found
  end

  test "a slug that names no library is a 404" do
    sign_in @owner
    get library_root_path("no-such-library-#{SecureRandom.hex(4)}")

    assert_response :not_found
  end
end
