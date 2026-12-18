# frozen_string_literal: true

require "test_helper"

# A member's role, over MCP. A member whose library role writes passes the
# write tools' gate on an open library, and the service that does the write
# asks the role (RoleGuard) for the action it really performs. A Viewer's
# library role writes nothing, so the gate itself asks about the row
# (FactorinLibrary::Tool#authorize_write!) and refuses wherever no grant
# raises them (GrantWritesTest is the grant's half). Either refusal comes back
# as text the model can relay, and nothing changes.
class MemberRoleWritesToolTest < ActiveSupport::TestCase
  setup do
    admin = create_user!("admin")
    @library = create_library!(name: "Member Roles", owner: admin)
    @note = create_note!(library: @library, name: "Note.md", user: admin).item
    @person = create_user!("member")
    @membership = add_member!(@library, @person, role: "viewer")
    @context = tool_context(@person)
  end

  def said(response) = response_text(response)

  test "a viewer creates and archives nothing" do
    out = ContentItems::CreateTool.call(kind: "note", name: "New.md", body: "x", library: @library.slug, server_context: @context)
    assert_match(/read-only: your role in this library does not write here/, said(out))
    assert_match(/does not write here/, said(ContentItems::ArchiveTool.call(id: @note.id, server_context: @context)))
    refute @note.reload.is_archived
    assert_nil @library.content_items.find_by(name: "New.md")
  end

  # Asked of a store that mints upload URLs, where a ticket could be handed
  # out at all: the role is asked before one is.
  test "a viewer is handed no attachment upload ticket" do
    out = FactorinLibrary.storage.stub(:uploads?, true) do
      Attachments::WriteTool.call(name: "big.bin", byte_size: 1024, content_type: "application/octet-stream",
        library: @library.slug, server_context: @context)
    end

    assert_match(/does not write here/, said(out))
  end

  test "a viewer writes no attachment inline" do
    out = Attachments::WriteTool.call(name: "small.txt", content: "hello", library: @library.slug, server_context: @context)

    assert_match(/does not write here/, said(out))
    assert_nil @library.content_items.find_by(name: "small.txt")
  end

  test "an editor edits and does not archive" do
    @membership.update!(role: "editor")

    assert_match(/\AWrote v/, said(ContentVersions::CreateTool.call(id: @note.id, payload: {body: "Edited"}, server_context: @context)))
    assert_match(/editor role in .+, which can't archive/, said(ContentItems::ArchiveTool.call(id: @note.id, server_context: @context)))
    refute @note.reload.is_archived
  end
end
