# frozen_string_literal: true

require "test_helper"

# A writer that says which version it read writes only while that is still
# the current one, through every service that writes a file; one that names
# none writes unguarded.
class VersionGuardTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("guard-owner")
    @library = create_library!(name: "Guarded", owner: @owner)
    @item = create_note!(library: @library, name: "Plan.md", body: "one", user: @owner).item
  end

  def current = @item.reload.current_version

  # Somebody else's write, after ours was read: version 2.
  def write_behind_our_back
    NoteManager.update!(item_id: @item.id, user: @owner, body: "theirs", source: "editor")
  end

  test "a base version that is current passes, as a number or as a form posts it" do
    ContentItem.transaction do
      assert_nil VersionGuard.hold!(@item, 1)
      assert_nil VersionGuard.hold!(@item, "1")
      assert_nil VersionGuard.hold!(@item, nil)
      assert_nil VersionGuard.hold!(@item, "")
    end
  end

  test "a base version that is not current is refused, naming the version there now" do
    write_behind_our_back

    error = assert_raises(VersionGuard::Stale) { ContentItem.transaction { VersionGuard.hold!(@item, 1) } }

    assert_equal 2, error.current_version.version_number
    assert_equal @item, error.content_item
    assert_match(/\AChanged since you read it \(now version 2, by .+ through Editor\)\. Nothing was written\. /, error.message)
    assert_match(/Read it again and reapply your change\.\z/, error.message)
  end

  # A request that read the current version before its write (an ETag to
  # answer, a page to draw) has that read in the query cache, and a write
  # another connection commits meanwhile does not clear it.
  test "a version committed after this request read the current one is still seen" do
    ContentVersion.cache do
      assert_equal 1, @item.current_version.version_number
      ContentVersion.with_connection do |connection|
        connection.raw_connection.exec_params(
          "UPDATE content_versions SET version_number = 2 WHERE content_item_id = $1", [@item.id]
        )
      end
      assert_equal 1, @item.current_version.version_number, "the cache was expected to answer"

      error = assert_raises(VersionGuard::Stale) { ContentItem.transaction { VersionGuard.hold!(@item, 1) } }
      assert_equal 2, error.current_version.version_number
    end
  end

  test "a base version that is not a number is an argument error, not a pass" do
    assert_raises(ArgumentError) { ContentItem.transaction { VersionGuard.hold!(@item, "latest") } }
  end

  test "an update over a newer version writes nothing" do
    write_behind_our_back

    assert_no_difference -> { @item.content_versions.count } do
      assert_raises(VersionGuard::Stale) do
        NoteManager.update!(item_id: @item.id, user: @owner, body: "mine", name: "Renamed.md", base_version: 1)
      end
    end
    assert_equal "theirs\n", current.payload["body"]
    assert_equal "Plan.md", @item.reload.name
  end

  test "an update on the version it read is written" do
    NoteManager.update!(item_id: @item.id, user: @owner, body: "mine", base_version: 1)

    assert_equal ["mine\n", 2], [current.payload["body"], current.version_number]
  end

  test "an import over a newer version writes nothing" do
    write_behind_our_back

    assert_no_difference -> { @item.content_versions.count } do
      assert_raises(VersionGuard::Stale) do
        ContentVersionImporter.call(content_item: @item, payload: {"body" => "mine"}, user: @owner, source: "mcp", base_version: 1)
      end
    end
    assert_equal "theirs\n", current.payload["body"]
  end

  test "the second of two writers that read the same version is refused" do
    first = ContentVersionImporter.call(content_item: @item, payload: {"body" => "first"}, user: @owner, source: "mcp", base_version: 1)

    assert_equal 2, first.version_number
    assert_raises(VersionGuard::Stale) do
      ContentVersionImporter.call(content_item: @item, payload: {"body" => "second"}, user: @owner, source: "mcp", base_version: 1)
    end
    assert_equal "first\n", current.payload["body"]
  end

  test "an archive of a file that changed since is refused" do
    write_behind_our_back

    assert_raises(VersionGuard::Stale) { NoteManager.archive!(item_id: @item.id, user: @owner, base_version: 1) }
    refute @item.reload.is_archived
  end

  test "a move of a file that changed since is refused" do
    folder = create_folder!(library: @library, name: "Elsewhere")
    write_behind_our_back

    assert_raises(VersionGuard::Stale) do
      NoteManager.move_to_folder!(item_id: @item.id, folder: folder, user: @owner, base_version: 1)
    end
    assert_nil @item.reload.folder_id
  end

  test "a rollback from a version that is no longer current is refused" do
    write_behind_our_back
    NoteManager.update!(item_id: @item.id, user: @owner, body: "theirs again")

    assert_raises(VersionGuard::Stale) do
      ContentItemRestorer.call(content_item: @item, target_version_number: 1, user: @owner, base_version: 2)
    end
    assert_equal 3, current.version_number
  end

  test "a write that names no base is written over whatever is there" do
    write_behind_our_back

    ContentVersionImporter.call(content_item: @item, payload: {"body" => "mine"}, user: @owner, source: "mcp")

    assert_equal ["mine\n", 3], [current.payload["body"], current.version_number]
  end
end
