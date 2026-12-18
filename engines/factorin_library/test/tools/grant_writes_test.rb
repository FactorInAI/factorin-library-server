# frozen_string_literal: true

require "test_helper"

# A member writes through MCP inside what an editor grant covers and nowhere
# else. A grant is a role on one folder, so a write by somebody whose library
# role does not write (a custom member, a Viewer) goes through the member's
# tool and the one gate every write tool shares
# (FactorinLibrary::Tool#authorize_write!), which asks ContentAccess about the
# row the way a page does. Past that gate the service asks the effective role
# for the action it really performs (RoleGuard), which is where an editor
# grant stops short of archiving.
#
# And what such a member is told about where a grant lets them write: the
# shelf (factorin_list_libraries, and the list a client is given at
# connection time) names those folders with their ids, since a model can only
# file into a folder it has been told the id of.
#
# The world, built here: @admin owns the library, which holds tasks/open/Task.md
# (@inside), Note.md at its root (@outside) and a folder elsewhere/ no grant
# covers; @person is a member of it only as a test makes them.
class GrantWritesTest < ActiveSupport::TestCase
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Granted Shelf", owner: @admin)
    @granted = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, parent: @granted, name: "open")
    @elsewhere = create_folder!(library: @library, name: "elsewhere")
    @inside = create_note!(library: @library, folder: @open, name: "Task.md", user: @admin).item
    @outside = create_note!(library: @library, name: "Note.md", user: @admin).item
    @person = create_user!("person")
  end

  # A custom member of the library holding one grant, on tasks/.
  def custom_context(role)
    @grant = grant!(@person, @granted, role: role)
    tool_context(@person)
  end

  def said(response) = response_text(response)

  def create_note(context, folder, name: "From a grant.md")
    ContentItems::CreateTool.call(kind: "note", name: name, body: "Hello", folder_id: folder&.id, library: @library.slug, server_context: context)
  end

  def write(context, item)
    ContentVersions::CreateTool.call(id: item.id, payload: {body: "Rewritten"}, server_context: context)
  end

  # ── Writes by a custom member ──────────────────────────────────────────────

  test "a viewer grant writes nothing, inside the granted folder or out of it" do
    context = custom_context("viewer")

    assert_no_difference -> { @library.content_items.count } do
      assert_match(/does not write here/, said(create_note(context, @granted)))
      assert_match(/does not write here/, said(create_note(context, nil)))
    end
    assert_no_difference -> { @inside.content_versions.count } do
      assert_match(/read-only/, said(write(context, @inside)))
    end
    assert_match(/read-only/, said(ContentItems::UpdateTool.call(id: @inside.id, name: "Renamed.md", server_context: context)))
    assert_match(/read-only/, said(ContentItems::ArchiveTool.call(id: @inside.id, server_context: context)))
    assert_equal "Task.md", @inside.reload.name
    refute @inside.is_archived
  end

  test "an editor grant creates and rewrites inside the granted folder and everything under it" do
    context = custom_context("editor")

    assert_difference -> { @granted.content_items.count }, 1 do
      refute create_note(context, @granted).error?
    end
    assert_difference -> { @open.content_items.count }, 1 do
      refute create_note(context, @open, name: "Deeper.md").error?
    end
    assert_difference -> { @inside.content_versions.count }, 1 do
      assert_match(/\AWrote v/, said(write(context, @inside)))
    end
  end

  test "an editor grant writes nothing at the library root or in a folder it does not cover" do
    context = custom_context("editor")

    assert_no_difference -> { @library.content_items.count } do
      assert_match(/does not write here/, said(create_note(context, nil)))
      # A folder outside the grant is not one a custom member can name at all.
      assert create_note(context, @elsewhere).error?
    end
    # Nor is an item outside it one they can address.
    assert_no_difference -> { @outside.content_versions.count } do
      assert write(context, @outside).error?
    end
    assert ContentItems::ArchiveTool.call(id: @outside.id, server_context: context).error?
    refute @outside.reload.is_archived
  end

  test "an editor grant moves a folder within the grant and never out of it" do
    context = custom_context("editor")
    refute ContentItems::CreateTool.call(kind: "folder", name: "Drafts", folder_id: @granted.id, server_context: context).error?
    drafts = @granted.children.find_by!(name: "Drafts")

    rooted = ContentItems::UpdateTool.call(id: drafts.id, move_to_root: true, server_context: context)
    assert_match(/read-only/, said(rooted))
    assert_equal @granted.id, drafts.reload.parent_id

    item_rooted = ContentItems::UpdateTool.call(id: @inside.id, move_to_root: true, server_context: context)
    assert_match(/read-only/, said(item_rooted))
    assert_equal @open.id, @inside.reload.folder_id

    moved = ContentItems::UpdateTool.call(id: drafts.id, folder_id: @open.id, server_context: context)
    refute moved.error?, said(moved)
    assert_equal @open.id, drafts.reload.parent_id
  end

  test "an editor grant does not archive: not an item under it, and not the granted folder" do
    context = custom_context("editor")

    assert_match(/editor role.*which can't archive/, said(ContentItems::ArchiveTool.call(id: @inside.id, server_context: context)))
    refute @inside.reload.is_archived

    # The granted folder itself is asked of the folder holding it, where a
    # custom member holds nothing.
    assert_match(/custom role.*which can't archive/, said(ContentItems::ArchiveTool.call(id: @granted.id, server_context: context)))
    refute @granted.reload.is_archived
  end

  test "a member grant archives inside the granted folder" do
    context = custom_context("member")

    archived = ContentItems::ArchiveTool.call(id: @inside.id, server_context: context)

    refute archived.error?, said(archived)
    assert @inside.reload.is_archived
  end

  test "a revoked grant closes the folder again" do
    context = custom_context("editor")
    @grant.destroy!

    assert_no_difference -> { @library.content_items.count } do
      assert create_note(context, @granted).error?
    end
    assert write(context, @inside).error?
  end

  # ── Writes by a Viewer, raised by a grant ──────────────────────────────────

  test "a viewer with an editor grant writes inside the granted folder and nowhere else" do
    viewer = create_user!("viewer")
    grant!(viewer, @granted, role: "editor", library_role: "viewer")
    context = tool_context(viewer)

    assert_difference -> { @granted.content_items.count }, 1 do
      refute create_note(context, @granted).error?
    end
    assert_match(/\AWrote v/, said(write(context, @inside)))

    assert_no_difference -> { @library.content_items.count } do
      assert_match(/does not write here/, said(create_note(context, nil)))
      assert_match(/does not write here/, said(create_note(context, @elsewhere)))
    end
    assert_no_difference -> { @outside.content_versions.count } do
      assert_match(/read-only/, said(write(context, @outside)))
    end
    assert_match(/read-only/, said(ContentItems::UpdateTool.call(id: @inside.id, move_to_root: true, server_context: context)))
    assert_equal @open.id, @inside.reload.folder_id
  end

  test "a viewer with an editor grant does not archive inside it" do
    viewer = create_user!("viewer")
    grant!(viewer, @granted, role: "editor", library_role: "viewer")

    out = ContentItems::ArchiveTool.call(id: @inside.id, server_context: tool_context(viewer))

    assert_match(/editor role.*which can't archive/, said(out))
    refute @inside.reload.is_archived
  end

  # A grant only ever raises: one below the role a member already holds takes
  # nothing away.
  test "a viewer grant takes nothing from a member who already writes" do
    member = create_user!("member")
    grant!(member, @granted, role: "viewer", library_role: "member")
    context = tool_context(member)

    refute create_note(context, @granted).error?
    refute ContentItems::ArchiveTool.call(id: @inside.id, server_context: context).error?
    assert @inside.reload.is_archived
  end

  # ── The shelf ──────────────────────────────────────────────────────────────

  # The person's line on the shelf, as factorin_list_libraries answers it.
  def shelf_line(user)
    shelf = response_text(Libraries::ListTool.call(server_context: tool_context(user, scopes: %w[content:read])))
    shelf.lines.map(&:chomp).find { |line| line.include?("library: #{@library.slug}") }
  end

  test "the shelf tells a custom member which folders they reach and which they can write in" do
    grant = grant!(@person, @granted, role: "viewer")
    assert_includes shelf_line(@person), "(library: #{@library.slug}, only the folders granted to you: #{@granted.path})"

    grant.update!(role: "editor")
    assert_includes shelf_line(@person),
      "only the folders granted to you: #{@granted.path}; you can write in #{@granted.path} (folder_id: #{@granted.id})"
  end

  test "the shelf tells a custom member with no grant that nothing is granted yet" do
    add_member!(@library, @person, role: "custom")

    assert_includes shelf_line(@person), "only the folders granted to you: none yet"
  end

  test "the shelf tells a viewer which folder a grant lets them write in" do
    grant!(@person, @granted, role: "editor", library_role: "viewer")

    assert_includes shelf_line(@person), "read-only, except the folder #{@granted.path} (folder_id: #{@granted.id}), which you can write in"
  end

  test "a member's shelf line is unchanged" do
    add_member!(@library, @person)

    assert_match(/\(library: #{Regexp.escape(@library.slug)}, read and write\)/, shelf_line(@person))
  end
end
