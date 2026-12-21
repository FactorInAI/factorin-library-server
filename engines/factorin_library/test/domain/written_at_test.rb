# frozen_string_literal: true

require "test_helper"

# When a file was written, beside when it arrived: kept where something
# outside the library knew it, and otherwise left nil so arrival stands.
class WrittenAtTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Written", owner: @owner)
  end

  test "a time is taken only when it could be real" do
    assert_equal Time.utc(2021, 3, 3), WrittenAt.clean("2021-03-03")
    assert_equal Time.utc(2021, 3, 3, 9, 30), WrittenAt.clean("2021-03-03T09:30:00Z")
    assert_equal Time.utc(2020, 1, 2), WrittenAt.clean(Date.new(2020, 1, 2))
    assert_nil WrittenAt.clean(Time.utc(1980, 1, 1)), "what a ZIP tool writes when it has no time"
    assert_nil WrittenAt.clean(1.day.from_now)
    assert_nil WrittenAt.clean("someday")
    assert_nil WrittenAt.clean(42)
  end

  test "frontmatter states when a file was first written and last changed" do
    dates = WrittenAt.from_frontmatter("Created" => "2019-04-01", "updated" => "2023-08-09")
    assert_equal Time.utc(2019, 4, 1), dates.first
    assert_equal Time.utc(2023, 8, 9), dates.last

    dated = WrittenAt.from_frontmatter("date" => "2018-02-03")
    assert_equal [Time.utc(2018, 2, 3)] * 2, [dated.first, dated.last], "date is both where nothing more specific is"
    assert_not WrittenAt.from_frontmatter(nil).present?
  end

  test "a note's frontmatter dates are kept on the file and on the version that states them" do
    note = create_note!(library: @library, name: "Field notes.md",
      body: "---\ncreated: 2019-04-01\nupdated: 2020-06-01\n---\nMoths in June.")
    item = note.item.reload

    assert_equal Time.utc(2019, 4, 1), item.written_at
    assert_equal Time.utc(2020, 6, 1), item.current_version.written_at
    assert_equal Time.utc(2019, 4, 1), item.written_on
  end

  test "an edit here that leaves the stated date standing is written when it was saved" do
    note = create_note!(library: @library, name: "Field notes.md",
      body: "---\ncreated: 2019-04-01\nupdated: 2020-06-01\n---\nMoths in June.")
    NoteManager.update!(item_id: note.item.id, body: "---\ncreated: 2019-04-01\nupdated: 2020-06-01\n---\nMoths in July.",
      user: @owner, source: "editor", coalesce: false)
    item = note.item.reload

    assert_equal 2, item.current_version.version_number
    assert_nil item.current_version.written_at
    assert_equal item.current_version.created_at, item.current_version.written_on
  end

  # Two writes that fold into one version: the second leaves the stated date
  # standing, so the version is the second write's, not the date's.
  test "an edit folded into a version that stated a date is written when it was saved" do
    note = create_note!(library: @library, name: "Field notes.md", source: "drive",
      body: "---\nupdated: 2020-06-01\n---\nMoths in June.")
    NoteManager.update!(item_id: note.item.id, body: "---\nupdated: 2020-06-01\n---\nMoths in July.",
      user: @owner, source: "drive")
    version = note.item.reload.current_version

    assert_equal 1, version.version_number, "the edit folded"
    assert_equal version.created_at, version.written_on
  end

  test "an edit folded into a version that changes the stated date is written then" do
    note = create_note!(library: @library, name: "Field notes.md", source: "drive",
      body: "---\nupdated: 2020-06-01\n---\nMoths in June.")
    NoteManager.update!(item_id: note.item.id, body: "---\nupdated: 2021-07-01\n---\nMoths in July.",
      user: @owner, source: "drive")
    version = note.item.reload.current_version

    assert_equal 1, version.version_number, "the edit folded"
    assert_equal Time.utc(2021, 7, 1), version.written_at
  end

  test "a file written here knows nothing older than its row" do
    item = create_note!(library: @library, name: "Today.md", body: "Fresh.").item.reload

    assert_nil item.written_at
    assert_equal item.created_at, item.written_on
  end

  test "a write that knows when the file was written records it" do
    written = WrittenAt::Dates.new(first: Time.utc(2017, 1, 1), last: Time.utc(2018, 1, 1))
    item = create_note!(library: @library, name: "Imported.md", body: "Old.", written: written).item.reload

    assert_equal Time.utc(2017, 1, 1), item.written_at
    assert_equal Time.utc(2018, 1, 1), item.current_version.written_at
  end
end
