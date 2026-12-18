# frozen_string_literal: true

require "test_helper"

# A folder's "Restore to a point in time" page: the time is chosen, the page
# says what a restore to it would do, and a person confirms.
class FolderRestoresTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("restore-admin")
    @library = create_library!(name: "Restore pages", owner: @admin)
    travel_to(2.days.ago) do
      @plans = create_folder!(library: @library, name: "Plans")
      @kept = create_note!(library: @library, folder: @plans, name: "Kept.md", body: "As it was.", user: @admin).item
      @gone = create_note!(library: @library, folder: @plans, name: "Gone.md", body: "Gone.", user: @admin).item
    end
    @yesterday = 1.day.ago
    NoteManager.update!(item_id: @kept.id, user: @admin, body: "Rewritten today.")
    NoteManager.archive!(item_id: @gone.id, user: @admin)
    @new = create_note!(library: @library, folder: @plans, name: "New.md", body: "Made today.", user: @admin).item
    sign_in @admin
  end

  def restore_path(**params) = library_restore_folder_path(@library.slug, id: @plans.id, **params)

  test "the folder's options offer the restore to someone who may archive in it" do
    get library_item_path(@library.slug, @plans.path)

    assert_response :success
    assert_select "a[href=?]", restore_path, text: /Restore to a point in time/
  end

  test "an editor is not offered it, and is told there is nothing at its address" do
    editor = create_user!("editor")
    add_member!(@library, editor, role: "editor")
    sign_in editor

    get library_item_path(@library.slug, @plans.path)
    assert_select "a[href=?]", restore_path, count: 0

    get restore_path(at: @yesterday.iso8601)
    assert_response :not_found

    post restore_path, params: {at: @yesterday.iso8601}
    assert_response :not_found
    assert_equal "Rewritten today.\n", @kept.reload.current_payload["body"]
  end

  # A library's own paths are whatever a person named them, and the restore
  # page's address takes none of them.
  test "a folder a library keeps at folders/Plans/restore is still its own page" do
    plans = create_folder!(library: @library, name: "Plans", parent: create_folder!(library: @library, name: "folders"))
    kept = create_folder!(library: @library, name: "restore", parent: plans)
    assert_equal "folders/Plans/restore", kept.path

    get library_item_path(@library.slug, kept.path)

    assert_response :success
    assert_select "h1", text: "restore"
    assert_select "input[type=datetime-local][name=at]", count: 0
  end

  test "the page asks for a time and says what a restore does not undo" do
    get restore_path

    assert_response :success
    assert_select "input[type=datetime-local][name=at]"
    assert_select "p", text: /Moves and renames stay as they are/
    assert_select "button", text: "Restore folder", count: 0
  end

  test "with a time chosen the page says what would change, and changes nothing" do
    assert_no_difference -> { ContentVersion.count } do
      get restore_path(at: @yesterday.iso8601)
    end

    assert_response :success
    assert_select "li", text: /Plans\/Kept\.md\s+v2 to v1/
    assert_select "li", text: /Plans\/Gone\.md/
    assert_select "li", text: /Plans\/New\.md/
    assert_select "form[action=?] button", restore_path, text: "Restore folder"
    assert_select "input[type=hidden][name=at][value=?]", @yesterday.iso8601
    assert @gone.reload.is_archived
  end

  test "View changes is every file the restore would change, as one diff, and changes nothing" do
    diff_path = library_restore_folder_diff_path(@library.slug, id: @plans.id, at: @yesterday.iso8601)
    get restore_path(at: @yesterday.iso8601)
    assert_select "button[data-resource-viewer-diff-url-param=?]", diff_path, text: "View changes"

    assert_no_difference -> { ContentVersion.count } do
      get diff_path
    end

    diff = response.parsed_body["diff"]
    assert_equal ["Plans/Gone.md", "Plans/Kept.md", "Plans/New.md"], diff.scan(/^diff --git a\/(\S+) b\/(\S+)$/).flatten.uniq - ["dev/null"]
    assert_match(/-Rewritten today\.\n\+As it was\./, diff)
    assert_match(/new file mode 100644\n--- \/dev\/null\n\+\+\+ b\/Plans\/Gone\.md/, diff)
    assert_match(/deleted file mode 100644\n--- a\/Plans\/New\.md/, diff)
    assert @gone.reload.is_archived
  end

  test "an editor gets no diff either" do
    editor = create_user!("diff-editor")
    add_member!(@library, editor, role: "editor")
    sign_in editor

    get library_restore_folder_diff_path(@library.slug, id: @plans.id, at: @yesterday.iso8601)
    assert_response :not_found
  end

  # What the page's button posts: the time, and the plan it showed.
  def shown_plan = FolderRestorer.plan(folder: @plans, at: Time.zone.parse(@yesterday.iso8601), user: @admin).fingerprint

  test "confirming restores the folder to that time" do
    get restore_path(at: @yesterday.iso8601)
    assert_select "input[type=hidden][name=plan][value=?]", shown_plan

    post restore_path, params: {at: @yesterday.iso8601, plan: shown_plan}

    assert_redirected_to library_item_path(@library.slug, @plans.path)
    assert_equal "As it was.\n", @kept.reload.current_payload["body"]
    refute @gone.reload.is_archived
    assert @new.reload.is_archived
  end

  test "confirming a plan the folder has moved on from restores nothing and shows the plan again" do
    shown = shown_plan
    later = create_note!(library: @library, folder: @plans, name: "Later.md", body: "Made after the preview.", user: @admin).item

    post restore_path, params: {at: @yesterday.iso8601, plan: shown}

    assert_redirected_to restore_path(at: @yesterday.iso8601)
    assert_match(/has changed since this preview/, flash[:alert])
    refute later.reload.is_archived
    assert_equal "Rewritten today.\n", @kept.reload.current_payload["body"]

    post restore_path, params: {at: @yesterday.iso8601}
    assert_redirected_to restore_path(at: @yesterday.iso8601)
    assert_equal "Rewritten today.\n", @kept.reload.current_payload["body"], "a confirmation names the plan it saw"
  end

  test "a time in the future is refused on the page, and nothing is restored" do
    get restore_path(at: 1.day.from_now.iso8601)
    assert_response :success
    assert_select "p", text: /Choose a time in the past/

    post restore_path, params: {at: 1.day.from_now.iso8601}
    assert_response :see_other
    assert_equal "Rewritten today.\n", @kept.reload.current_payload["body"]
  end

  test "a mirror is not offered the restore, and its page says why" do
    @plans.build_or_find_git_source.update!(source: "github", source_url: "https://github.com/example/plans")

    get library_item_path(@library.slug, @plans.path)
    assert_select "a[href=?]", restore_path, count: 0

    get restore_path(at: @yesterday.iso8601)
    assert_response :success
    assert_select "p", text: /synced from/
  end

  test "another library's folder is not found" do
    stranger = create_user!("stranger")
    create_library!(name: "Elsewhere", owner: stranger)
    sign_in stranger

    post restore_path, params: {at: @yesterday.iso8601}

    refute response.successful?
    assert @gone.reload.is_archived
    assert_equal "Rewritten today.\n", @kept.reload.current_payload["body"]
  end
end
