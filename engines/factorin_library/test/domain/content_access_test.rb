# frozen_string_literal: true

require "test_helper"

# The one definition of what a person may do with a thing in a library. Every
# surface asks ContentAccess, so what is pinned here is what every surface
# agrees on: two levels and a refusal, and nothing public.
#
# The world, built here: @member owns the library (its admin), @custom is not
# a member of it until a test makes them one. The library holds:
#
#   Loose.md               an item at the library root
#   tasks/open/Task.md     @item, in @child, in @folder
#   github-search/         @elsewhere, a root folder beside @folder
class ContentAccessTest < ActiveSupport::TestCase
  setup do
    @member = create_user!("owner")
    @library = create_library!(name: "Access Orchard", owner: @member)
    @custom = create_user!("custom")
    @folder = create_folder!(library: @library, name: "tasks")
    @child = create_folder!(library: @library, parent: @folder, name: "open")
    @elsewhere = create_folder!(library: @library, name: "github-search")
    @item = create_note!(library: @library, folder: @child, name: "Task", user: @member).item
    refute @library.users.exists?(id: @custom.id), "the setup must not make them a member of the library"
  end

  test "a member outside a mirror in a library open to writes is editable" do
    access = ContentAccess.for(@member, @item)
    assert_equal :editable, access.level
    assert access.viewable?
    assert access.editable?
    assert access.member?
    assert access.whole?
    refute access.read_only?
    assert access.histories?
  end

  test "a member inside a mirror is read-only but keeps history" do
    @folder.stub(:local_edits_forbidden?, true) do
      access = ContentAccess.for(@member, @folder)
      assert_equal :read_only, access.level
      refute access.editable?
      assert access.histories?
    end
  end

  # The mirror's own root: editable, since its row is the person's, and
  # taking nothing, since its contents are the repository's.
  test "a member at a mirror's root is editable but may add nothing there" do
    mirror = Folder.create!(library: @library, name: "vendor")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/x", default_branch: "main")
    inside = Folder.create!(library: @library, parent: mirror, name: "docs")

    access = ContentAccess.for(@member, mirror)
    assert access.editable?
    refute access.accepts_children?
    assert_equal :read_only, ContentAccess.for(@member, inside).level
  end

  test "a member of a library the host has closed to writes is read-only" do
    @folder.library.stub(:read_only?, true) do
      assert_equal :read_only, ContentAccess.for(@member, @folder).level
    end
  end

  test "a stranger gets nothing" do
    access = ContentAccess.for(@custom, @item)
    assert_equal :none, access.level
    refute access.viewable?
    refute access.member?
    refute access.role_permits?(:view)
    refute access.histories?
  end

  test "nobody signed in gets nothing" do
    refute ContentAccess.for(nil, @item).viewable?
    refute ContentAccess.for(nil, @folder).viewable?
  end

  test "a viewer grant makes its folder read-only for a custom member" do
    grant_custom!(@folder)
    access = ContentAccess.for(@custom, @folder)
    assert_equal :read_only, access.level
    assert access.member?, "a custom member is a member"
    refute access.whole?, "and reaches only what a grant names"
    refute access.editable?
    assert_equal LibraryRole.new("custom"), access.library_role
    assert_equal LibraryRole.new("viewer"), access.role
  end

  test "a grant covers the folders and items beneath it" do
    grant_custom!(@folder)
    assert ContentAccess.for(@custom, @child).read_only?
    assert ContentAccess.for(@custom, @item).read_only?
  end

  test "a grant does not reach up or sideways" do
    grant_custom!(@child)
    refute ContentAccess.for(@custom, @folder).viewable?, "the parent of a granted folder stays closed"
    refute ContentAccess.for(@custom, @elsewhere).viewable?
  end

  test "a custom member with no grant reads nothing" do
    add_member!(@library, @custom, role: LibraryRole::CUSTOM)
    access = ContentAccess.for(@custom, @item)
    assert_equal :none, access.level
    assert access.member?
    refute access.whole?
    refute access.role_permits?(:view)
  end

  # History goes with reading.
  test "a grant carries version history" do
    grant_custom!(@folder, role: "member")
    access = ContentAccess.for(@custom, @item)
    assert access.viewable?
    assert access.histories?
    assert access.allows?(:history)
  end

  test "an editor grant writes inside the folder and does not archive" do
    grant_custom!(@folder, role: "editor")

    [@folder, @child, @item].each do |record|
      access = ContentAccess.for(@custom, record)
      assert_equal :editable, access.level
      assert access.accepts_children?
      assert access.allows?(:edit)
      refute access.archivable?
    end
    # What is in the folder moves; the granted folder itself is its parent's.
    assert ContentAccess.for(@custom, @child).allows?(:move)
    refute ContentAccess.for(@custom, @folder).allows?(:move)
    refute ContentAccess.for(@custom, @elsewhere).viewable?
  end

  test "a member grant archives inside the folder" do
    grant_custom!(@folder, role: "member")
    assert ContentAccess.for(@custom, @item).archivable?
  end

  test "a viewer with an editor grant writes inside the folder and reads everywhere else" do
    grant_custom!(@folder, role: "editor", library_role: "viewer")

    inside = ContentAccess.for(@custom, @item)
    assert inside.editable?
    assert inside.whole?

    outside = ContentAccess.for(@custom, @elsewhere)
    assert_equal :read_only, outside.level
    refute outside.accepts_children?
  end

  test "a grant below the library role lowers nothing" do
    grant_custom!(@folder, role: "viewer", library_role: "member")
    access = ContentAccess.for(@custom, @item)
    assert access.editable?
    assert access.archivable?
  end

  test "a viewer grant accepts nothing" do
    grant_custom!(@folder)
    refute ContentAccess.for(@custom, @folder).accepts_children?
  end

  test "an item at the library root is never granted" do
    grant_custom!(@folder, role: "member")
    loose = create_note!(library: @library, name: "Loose", user: @member).item
    refute ContentAccess.for(@custom, loose).viewable?
  end

  test "a facade answers as the row beneath it" do
    grant_custom!(@folder)
    facade = ContentKind[@item.kind].facade_class.new(@item)
    assert ContentAccess.for(@custom, facade).read_only?
    assert ContentAccess.for(@member, facade).editable?
  end

  test "a removed grant reads nothing" do
    grant = grant_custom!(@folder)
    assert ContentAccess.for(@custom, @item).viewable?
    grant.destroy!
    refute ContentAccess.for(@custom, @item).viewable?
  end

  test "a removed membership takes its grants with it" do
    grant = grant_custom!(@folder)
    grant.library_membership.destroy!
    access = ContentAccess.for(@custom, @item)
    refute access.viewable?
    refute access.member?
  end

  test "a mirror under an editor grant is read-only" do
    inside = Folder.create!(library: @library, parent: @folder, name: "vendor")
    inside.create_git_source!(source: "github", source_url: "https://github.com/cloudflare/skills", default_branch: "main")
    docs = Folder.create!(library: @library, parent: inside, name: "docs")
    grant_custom!(@folder, role: "editor")

    access = ContentAccess.for(@custom, docs)
    assert_equal :read_only, access.level
    refute access.accepts_children?
    refute ContentAccess.for(@custom, inside.reload).accepts_children?
  end

  test "an editor grant in a library the host has closed to writes is read-only" do
    grant_custom!(@folder, role: "editor")
    @folder.library.stub(:read_only?, true) do
      access = ContentAccess.for(@custom, @folder)
      assert_equal :read_only, access.level
      refute access.accepts_children?
    end
  end

  test "a link is viewable when the record it resolved to is" do
    grant_custom!(@child)
    assert ContentAccess.link_viewable?(@custom, {content_item: @item})
    refute ContentAccess.link_viewable?(@custom, {folder: @folder})
    refute ContentAccess.link_viewable?(@custom, nil)
  end

  test "a viewer reads a library read-only" do
    access = ContentAccess.for(member_with("viewer"), @item)
    assert_equal :read_only, access.level
    assert access.allows?(:view)
    refute access.allows?(:edit)
    assert access.histories?
  end

  test "an editor edits but does not archive" do
    access = ContentAccess.for(member_with("editor"), @item)
    assert access.editable?
    assert access.allows?(:move)
    refute access.archivable?
  end

  test "a member archives" do
    assert ContentAccess.for(member_with("member"), @item).archivable?
  end

  private

  # A role on `folder` for @custom, whose membership is custom unless told
  # otherwise.
  def grant_custom!(folder, role: "viewer", library_role: LibraryRole::CUSTOM)
    grant!(@custom, folder, role: role, library_role: library_role)
  end

  # The owner is always Admin, so a lower rung needs a member who is not the owner.
  def member_with(role) = add_member!(@library, create_user!(role), role: role).user
end
