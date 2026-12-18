# frozen_string_literal: true

require "test_helper"

# The version a model read, over MCP: factorin_read hands it out, and
# factorin_write, factorin_move and factorin_archive take it back as
# base_version and refuse when the file has moved on. factorin_read reads an
# earlier version, and factorin_write rolls back to one.
class VersionGuardToolsTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("tools-owner")
    @library = create_library!(name: "Guarded tools", owner: @owner)
    @item = create_note!(library: @library, name: "Plan.md", body: "one", user: @owner).item
    @context = tool_context(@owner)
  end

  def said(response) = response_text(response)

  def read(**arguments) = ContentItems::ReadTool.call(id: @item.id, server_context: @context, **arguments)

  def write(**arguments) = ContentVersions::CreateTool.call(id: @item.id, server_context: @context, **arguments)

  def current = @item.reload.current_version

  test "a read names the version it read" do
    assert_equal 1, read.structured_content[:version]
    refute read.structured_content.key?(:current_version)
  end

  test "two agents read a note, the first writes, and the second's write on the old version changes nothing" do
    first_read = read.structured_content[:version]
    second_read = read.structured_content[:version]

    first = write(payload: {body: "the first agent's"}, base_version: first_read)
    refute first.error?, said(first)

    second = assert_no_difference -> { @item.content_versions.count } do
      write(payload: {body: "the second agent's"}, base_version: second_read)
    end

    assert second.error?
    assert_match(/Changed since you read it \(now version 2, by .+ through MCP\)\. Nothing was written\. Read it again and reapply your change\./, said(second))
    assert_equal "the first agent's\n", current.payload["body"]
  end

  test "edits take a base version too" do
    write(payload: {body: "moved on"})

    refused = write(edits: [{old_text: "moved", new_text: "raced"}], base_version: 1)

    assert refused.error?
    assert_match(/Changed since you read it/, said(refused))
    assert_equal "moved on\n", current.payload["body"]
  end

  # Another writer's version that commits while this write waits for the
  # file: it is there by the time the file is held, which is when the edits
  # are applied.
  def while_waiting_for_the_file(body)
    landed = false
    arrive = lambda do |*|
      next if landed

      landed = true
      NoteManager.update!(item_id: @item.id, user: @owner, body: body)
    end
    VersionGuard.stub(:hold!, arrive) { yield }
  end

  test "edits to different lines by two agents both stand" do
    write(payload: {body: "alpha\nbeta"})

    second = while_waiting_for_the_file("ALPHA\nbeta") do
      write(edits: [{old_text: "beta", new_text: "BETA"}])
    end

    refute second.error?, said(second)
    assert_equal "ALPHA\nBETA\n", current.payload["body"]
  end

  test "an edit whose text another agent changed first is refused, with nothing written" do
    write(payload: {body: "alpha\nbeta"})

    second = while_waiting_for_the_file("alpha\ngamma") do
      write(edits: [{old_text: "beta", new_text: "BETA"}])
    end

    assert second.error?
    assert_match(/old_text is not in the body/, said(second))
    # The other writer's version is written here inside the refused write's
    # own transaction, so it goes with it; what holds is that the edit did not.
    refute_includes current.payload["body"], "BETA"
  end

  test "a payload write that names no base is accepted as it always was" do
    write(payload: {body: "moved on"})

    blind = write(payload: {body: "over the top"})

    refute blind.error?, said(blind)
    assert_equal 3, current.version_number
  end

  test "a move and an archive of a file that changed since are refused" do
    folder = create_folder!(library: @library, name: "Elsewhere")
    write(payload: {body: "moved on"})

    moved = ContentItems::UpdateTool.call(id: @item.id, folder_id: folder.id, base_version: 1, server_context: @context)
    renamed = ContentItems::UpdateTool.call(id: @item.id, name: "Other.md", base_version: 1, server_context: @context)
    archived = ContentItems::ArchiveTool.call(id: @item.id, base_version: 1, server_context: @context)

    [moved, renamed, archived].each do |refused|
      assert refused.error?
      assert_match(/Changed since you read it \(now version 2/, said(refused))
    end
    assert_equal [nil, "Plan.md", false], @item.reload.then { [it.folder_id, it.name, it.is_archived] }
  end

  test "a move and an archive on the version read go through" do
    folder = create_folder!(library: @library, name: "Elsewhere")

    moved = ContentItems::UpdateTool.call(id: @item.id, folder_id: folder.id, name: "Moved.md", base_version: 1, server_context: @context)
    refute moved.error?, said(moved)
    assert_equal "Elsewhere/Moved.md", @item.reload.path

    archived = ContentItems::ArchiveTool.call(id: @item.id, base_version: 1, server_context: @context)
    refute archived.error?, said(archived)
    assert @item.reload.is_archived
  end

  test "a move with a rename the destination cannot take moves nothing" do
    folder = create_folder!(library: @library, name: "Elsewhere")
    create_note!(library: @library, folder: folder, name: "Taken.md", body: "here first", user: @owner)

    refused = ContentItems::UpdateTool.call(id: @item.id, folder_id: folder.id, name: "Taken.md", base_version: 1, server_context: @context)

    assert refused.error?
    assert_equal "Plan.md", @item.reload.path
  end

  test "a base version sent for a folder is refused, since a folder has none" do
    folder = create_folder!(library: @library, name: "Elsewhere")

    moved = ContentItems::UpdateTool.call(id: folder.id, name: "Renamed", base_version: 1, server_context: @context)
    archived = ContentItems::ArchiveTool.call(id: folder.id, base_version: 1, server_context: @context)

    [moved, archived].each do |refused|
      assert refused.error?
      assert_match(/base_version is a file's version/, said(refused))
    end
    assert_equal ["Elsewhere", false], folder.reload.then { [it.name, it.is_archived] }
  end

  test "an earlier version is read by its number, and says which one is current" do
    write(payload: {body: "two"})

    earlier = read(version: 1).structured_content

    assert_equal "one\n", earlier[:payload]["body"]
    assert_equal [1, 2], [earlier[:version], earlier[:current_version]]
    assert_equal "two\n", read.structured_content[:payload]["body"]
  end

  test "a version the file does not have is not found" do
    missing = read(version: 9)

    assert missing.error?
    assert_match(/has no version 9/, said(missing))
  end

  test "an earlier version of an attachment is its bytes as they were" do
    attachment = create_attachment!(library: @library, name: "tides.csv", bytes: "hour,height\n", content_type: "text/csv", user: @owner)
    AttachmentManager.update!(item_id: attachment.id, user: @owner, io: StringIO.new("hour,height\n6,2.1\n"),
      byte_size: 18, content_type: "text/csv")

    earlier = ContentItems::ReadTool.call(id: attachment.id, version: 1, server_context: @context).structured_content

    assert_equal "hour,height\n", earlier[:content]
    assert_equal [1, 2], [earlier[:version], earlier[:current_version]]
  end

  test "a version of a folder is refused" do
    folder = create_folder!(library: @library, name: "Elsewhere")

    refused = ContentItems::ReadTool.call(id: folder.id, version: 1, server_context: @context)

    assert refused.error?
    assert_match(/version is a file's/, said(refused))
  end

  test "restore_version rolls the file back and records the version it rolled back to" do
    write(payload: {body: "two"})

    rolled = write(restore_version: 1, message: "Back to the first draft")

    refute rolled.error?, said(rolled)
    assert_match(/back to v1, as v3/, said(rolled))
    assert_equal ["one\n", "rollback", 1, "Back to the first draft"],
      current.then { [it.payload["body"], it.source, it.rollback_version_number, it.message] }
    assert_equal @owner, current.user
  end

  test "restore_version on a version that is no longer the one read is refused" do
    write(payload: {body: "two"})
    write(payload: {body: "three"})

    refused = write(restore_version: 1, base_version: 2)

    assert refused.error?
    assert_match(/Changed since you read it/, said(refused))
    assert_equal 3, current.version_number
  end

  test "a write names exactly one of edits, payload and restore_version" do
    [{}, {payload: {body: "x"}, restore_version: 1}, {edits: [{old_text: "one", new_text: "x"}], payload: {body: "x"}}].each do |arguments|
      refused = write(**arguments)

      assert refused.error?
      assert_match(/send edits, payload or restore_version, exactly one/, said(refused))
    end
    assert_equal 1, current.version_number
  end

  test "a viewer rolls nothing back" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    write(payload: {body: "two"})

    refused = ContentVersions::CreateTool.call(id: @item.id, restore_version: 1, server_context: tool_context(viewer))

    assert refused.error?
    assert_match(/does not write here/, said(refused))
    assert_equal 2, current.version_number
  end

  test "an editor rolls back, since a rollback is a write" do
    editor = create_user!("editor")
    add_member!(@library, editor, role: "editor")
    write(payload: {body: "two"})

    rolled = ContentVersions::CreateTool.call(id: @item.id, restore_version: 1, server_context: tool_context(editor))

    refute rolled.error?, said(rolled)
    assert_equal editor, current.user
  end

  test "a file under a mirror is not rolled back" do
    mirror = create_folder!(library: @library, name: "upstream")
    mirrored = create_note!(library: @library, folder: mirror, name: "Readme.md", body: "one", user: @owner).item
    NoteManager.update!(item_id: mirrored.id, user: @owner, body: "two")
    mirror.build_or_find_git_source.update!(source: "github", source_url: "https://github.com/example/upstream")

    refused = ContentVersions::CreateTool.call(id: mirrored.id, restore_version: 1, server_context: tool_context(@owner))

    assert refused.error?
    assert_equal 2, mirrored.reload.current_version.version_number
  end
end
