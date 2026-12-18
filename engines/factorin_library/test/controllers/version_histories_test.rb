# frozen_string_literal: true

require "test_helper"

# A history tab loads a page at a time into its frame: an item's and a
# skill's. Whoever reads the record reads its history, a custom member
# through a grant included; anyone else gets the 404 a missing record gets.
class VersionHistoriesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Archive", owner: @admin)
    @folder = create_folder!(library: @library, name: "Shelf")
    @note = create_note!(library: @library, folder: @folder, name: "Plan.md", body: "a", user: @admin, source: "editor")
    @skill = create_skill!(library: @library, name: "tidy-notes", parent: @folder, user: @admin)
    SkillVersioner.record!(@skill, source: "editor", user: @admin)
  end

  def item_history(before: nil) = LibraryPathBuilder.page_path(@note.item, library: @library, mode: "history", before: before)

  def skill_history = LibraryPathBuilder.page_path(@skill, library: @library, mode: "history")

  test "a member loads an item's history and a skill's into their frames" do
    sign_in @admin

    get item_history
    assert_response :success
    assert_select "turbo-frame#versions_content_item_#{@note.item.id} li article", count: 1

    get skill_history
    assert_response :success
    assert_select "turbo-frame#versions_folder_#{@skill.id} li article", count: 1
  end

  test "a later page is drawn into the frame the page before it left" do
    sign_in @admin

    get item_history(before: 2)
    assert_response :success
    assert_select "turbo-frame#versions_content_item_#{@note.item.id}_before_2 li article", count: 1
  end

  test "a custom member reads the history under a grant, and not outside one" do
    reader = create_user!("reader")
    elsewhere = create_note!(library: @library, name: "Elsewhere.md", body: "b", user: @admin)
    grant!(reader, @folder)
    sign_in reader

    get item_history
    assert_response :success
    get skill_history
    assert_response :success

    get LibraryPathBuilder.page_path(elsewhere.item, library: @library, mode: "history")
    assert_response :not_found
  end

  test "a stranger gets a 404 for a skill's history" do
    sign_in create_user!("stranger")

    get skill_history
    assert_response :not_found
  end

  # A history is a mode on the record's own address, so it claims no path: a
  # folder named "folders" or "content_items" holds whatever any folder does.
  test "paths that look like a history's are the library's own" do
    sign_in @admin
    folders = create_folder!(library: @library, name: "folders")
    reports = create_folder!(library: @library, name: "reports", parent: folders)
    create_folder!(library: @library, name: "versions", parent: reports)
    items = create_folder!(library: @library, name: "content_items")
    create_note!(library: @library, folder: create_folder!(library: @library, name: "reports", parent: items),
      name: "versions.md", body: "# Kept", user: @admin)

    get "/#{@library.slug}/folders/reports/versions"
    assert_response :success
    assert_select "turbo-frame[id^=versions_]", count: 0

    get "/#{@library.slug}/content_items/reports/versions.md"
    assert_response :success
    assert_includes response.body, "Kept"
  end

  test "a folder has no history to ask for" do
    sign_in @admin

    get LibraryPathBuilder.page_path(@folder, library: @library, mode: "history")
    assert_response :not_found
  end
end
