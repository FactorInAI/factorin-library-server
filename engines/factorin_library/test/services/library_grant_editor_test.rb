# frozen_string_literal: true

require "test_helper"

# The form object of a member's Folders page: the rows it is given are the
# member's grants, so it adds, changes and removes in one save.
class LibraryGrantEditorTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Granting", owner: create_user!("owner"))
    @person = create_user!("person")
    @membership = add_member!(@library, @person, role: "custom")
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, parent: @tasks, name: "open")
    @skill = create_skill!(library: @library, name: "github-search")
    @task = create_note!(library: @library, folder: @tasks, name: "Task.md").item
  end

  # The rows as the form posts them: keyed by index, one folder and its role each.
  def editor(*pairs)
    LibraryGrantEditor.new(membership: @membership,
      grants: pairs.each_with_index.to_h { |(folder, role), index| [index.to_s, {"folder_id" => folder&.id.to_s, "role" => role}] })
  end

  def hold!(folder, role = "viewer")
    @membership.library_grants.create!(library: @library, folder: folder, role: role)
  end

  def held = @membership.library_grants.reload.pluck(:folder_id, :role).to_h

  test "adds a folder at the role its row gives" do
    assert editor([@tasks, "editor"]).save

    grant = @membership.library_grants.find_by!(folder: @tasks)
    assert_equal "editor", grant.role
    assert_equal @library, grant.library
    assert ContentAccess.for(@person, @task).editable?
  end

  test "a row with no role is a viewer's, and a row with no folder is ignored" do
    assert_equal "viewer", LibraryGrantEditor::DEFAULT_ROLE
    assert editor([@tasks, ""], [nil, "admin"]).save

    assert_equal({@tasks.id => "viewer"}, held)
  end

  test "changes a role, removes a folder left out, and adds one, in one save" do
    hold!(@tasks)
    hold!(@skill)

    assert editor([@tasks, "editor"], [@open, "member"]).save

    assert_equal({@tasks.id => "editor", @open.id => "member"}, held)
    assert_not ContentAccess.for(@person, @skill).viewable?
  end

  test "no rows leaves the member with no folders, and the membership" do
    hold!(@tasks)

    assert editor.save

    assert_empty held
    assert LibraryMembership.exists?(@membership.id)
  end

  test "a folder named twice keeps its last row" do
    assert editor([@tasks, "viewer"], [@tasks, "member"]).save

    assert_equal({@tasks.id => "member"}, held)
  end

  test "a role off the ladder, or custom, changes nothing" do
    hold!(@tasks)

    %w[custom owner].each do |role|
      form = editor([@tasks, role], [@skill, "editor"])
      assert_not form.save
      assert form.errors.of_kind?(:base, :role_invalid)
    end

    assert_equal({@tasks.id => "viewer"}, held)
  end

  test "a folder of another library, or an archived one, is refused, and nothing else is saved" do
    hold!(@tasks)
    archived = create_folder!(library: @library, name: "Old")
    archived.update_columns(is_archived: true)
    elsewhere = create_folder!(library: create_library!(name: "Elsewhere", owner: create_user!("other")), name: "theirs")

    [elsewhere, archived].each do |folder|
      form = editor([@tasks, "admin"], [folder, "viewer"])
      assert_not form.save
      assert form.errors.of_kind?(:base, :folder_invalid)
    end

    assert_equal({@tasks.id => "viewer"}, held)
  end

  test "draws what the member holds, by path, until rows are posted" do
    hold!(@open, "editor")
    hold!(@skill)

    expected = [@skill, @open].sort_by { it.path.downcase }.map { {"folder_id" => it.id, "role" => (it == @open) ? "editor" : "viewer"} }
    assert_equal expected, LibraryGrantEditor.new(membership: @membership).grants
    assert_equal [{"folder_id" => @tasks.id, "role" => "member"}], editor([@tasks, "member"]).grants
  end

  # A grant only raises, so one below the library role is harmless and allowed.
  test "a grant may sit below the member's library role" do
    @membership.update!(role: "member")

    assert editor([@tasks, "viewer"]).save
    assert ContentAccess.for(@person, @task).archivable?
  end
end
