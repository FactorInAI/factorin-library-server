# frozen_string_literal: true

require "test_helper"

# A role is enforced where a web write arrives, not only by the forms it hides:
# a Viewer writes nothing and an Editor removes nothing
# (GrantScoped#authorize_granted_write). A viewer's forged note writes, uploads
# and rollbacks are LibraryWritesTest's.
class LibraryRoleWritesTest < ActionDispatch::IntegrationTest
  setup do
    owner = create_user!("owner")
    @library = create_library!(name: "Roles", owner: owner)
    @folder = create_folder!(library: @library, name: "tasks")
    @note = create_note!(library: @library, name: "Test Note One.md")
    @person = create_user!("person")
  end

  def join_as(role)
    add_member!(@library, @person, role: role)
    sign_in @person
  end

  test "a viewer's folder update is refused" do
    join_as("viewer")

    patch library_item_url(@library.slug, @folder.path), params: {folder: {name: "Renamed"}}

    assert_response :not_found
    assert_equal "tasks", @folder.reload.name
  end

  test "an editor edits a note but does not delete it or a folder" do
    join_as("editor")

    delete library_item_url(@library.slug, @note.to_param)
    assert_response :not_found
    assert_not @note.item.reload.is_archived

    delete library_folder_url(@library.slug, id: @folder.id)
    assert_response :not_found
    assert_not @folder.reload.is_archived
  end

  test "a member still deletes" do
    join_as("member")

    delete library_item_url(@library.slug, @note.to_param)

    assert @note.item.reload.is_archived
  end
end
