# frozen_string_literal: true

require "test_helper"

# The activity on the library's own page, and the pages of it that load after
# (LibraryRootController#activity, at ?mode=activity).
class LibraryActivityPageTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user!("owner")
    @owner.update!(name: "Dana Reyes")
    @library = create_library!(name: "Active Orchard", owner: @owner)
  end

  def note!(name, **options) = create_note!(library: @library, name: name, user: @owner, **options).item

  def rows = css_select("turbo-frame#library_activity li article")

  test "the page says what changed, by whom, through what and when, and links the file and its diff" do
    note = note!("Plan.md")
    NoteManager.update!(item_id: note.id, user: @owner, body: "Second", source: "editor", message: "Tighter")
    sign_in @owner
    get library_root_path(@library.slug)

    assert_response :success
    assert_equal 2, rows.size
    row = rows.first
    assert_includes row.text.squish, "Edited Plan.md via"
    assert_includes row.text, "Editor"
    assert_includes row.text, "by Dana Reyes"
    assert_includes row.text, "Tighter"
    assert_equal 1, row.css("time[datetime]").size
    assert_equal 1, row.css("a[href='#{LibraryPathBuilder.page_path(note, library: @library)}']").size
    diff = library_diff_content_item_version_path(@library.slug, note.id, 2)
    assert_equal diff, row.css("button[data-resource-viewer-diff-url-param]").first["data-resource-viewer-diff-url-param"]
    assert_select "turbo-cable-stream-source", minimum: 1
    assert_select "turbo-frame#library_activity[complete][src=?]", library_root_path(@library.slug, mode: :activity)
  end

  # Turbo raises on a frame answered with its own address, and the feed would
  # then never load again.
  test "what the frame loads carries no address of its own" do
    note!("Plan.md")
    sign_in @owner
    get library_root_path(@library.slug, mode: :activity)

    assert_equal 1, rows.size
    assert_select "turbo-frame#library_activity:not([src])", count: 1
  end

  test "an archived file is named with no link to it or its diff" do
    note = note!("Gone.md")
    NoteManager.archive!(item_id: note.id, user: @owner, source: "editor")
    sign_in @owner
    get library_root_path(@library.slug, mode: :activity)

    assert_response :success
    assert_equal ["Archived Gone.md via", "Created Gone.md via"], rows.map { it.css("span span").first.text.squish }
    assert_empty rows.css("a")
    assert_empty rows.css("button")
  end

  test "older activity loads into the frame the page before it left" do
    (LibraryActivity::PER_PAGE + 2).times { |i| travel_to((60 - i).minutes.ago) { note!("Note #{i}.md") } }
    sign_in @owner
    get library_root_path(@library.slug)

    assert_equal LibraryActivity::PER_PAGE, rows.size
    older = css_select("turbo-frame#library_activity turbo-frame[loading=lazy]").first
    get older["src"]

    assert_response :success
    assert_select "turbo-frame##{older["id"]} li article", count: 2
    assert_includes response.body, "Note 0.md"
    assert_select "turbo-frame[loading=lazy]", count: 0
  end

  test "a library nothing has happened in says what will be here" do
    sign_in @owner
    get library_root_path(@library.slug, mode: :activity)

    assert_response :success
    assert_includes response.body, "No activity yet."
  end

  test "a viewer sees it, and a custom member sees what their grants reach" do
    shared = create_folder!(library: @library, name: "Shared")
    note!("Granted.md", folder: shared)
    note!("Elsewhere.md")
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    sign_in viewer
    get library_root_path(@library.slug, mode: :activity)
    assert_equal 2, rows.size

    reader = create_user!("reader")
    grant!(reader, shared)
    sign_in reader
    get library_root_path(@library.slug, mode: :activity)
    assert_response :success
    assert_equal 1, rows.size
    assert_not_includes response.body, "Elsewhere.md"
  end

  test "a stranger, a visitor and a time that is none are turned away" do
    get library_root_path(@library.slug, mode: :activity)
    assert_response :redirect

    sign_in create_user!("stranger")
    get library_root_path(@library.slug, mode: :activity)
    assert_response :not_found

    sign_in @owner
    get library_root_path(@library.slug, mode: :activity, before: "yesterday")
    assert_response :not_found
  end
end
