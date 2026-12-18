require "test_helper"

# A grant is (membership, folder, role) and nothing else: who the person is
# and what they reach library-wide are the membership's facts.
class LibraryGrantTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Grant Orchard", owner: @owner)
    @folder = @library.folders.create!(name: "Client work")
    @membership = add_member!(@library, create_user!("custom"), role: LibraryRole::CUSTOM)
  end

  test "a grant carries no email, login, token or inviter of its own" do
    assert_empty LibraryGrant.column_names & %w[email user_id token invited_by_id]
    assert_includes LibraryGrant.column_names, "library_membership_id"
    assert_includes LibraryGrant.column_names, "role"
  end

  test "a grant is a member's role on a folder, reached from both" do
    grant = @library.library_grants.create!(library_membership: @membership, folder: @folder, role: "editor")

    assert_equal [grant], @membership.library_grants.to_a
    assert_equal [grant], @folder.library_grants.to_a
    assert_equal LibraryRole.new("editor"), grant.library_role
  end

  # Admin adds managing the library, which only a membership is asked, so a
  # folder carries the rungs that reach content and no more.
  test "a grant carries viewer, editor or member, and never custom or admin" do
    assert_equal %w[viewer editor member], LibraryRole::GRANTABLE
    LibraryRole::GRANTABLE.each do |role|
      assert @library.library_grants.new(library_membership: @membership, folder: @folder, role: role).valid?, role
    end

    ["custom", "admin", "owner", "", nil].each do |role|
      grant = @library.library_grants.new(library_membership: @membership, folder: @folder, role: role)
      assert_not grant.valid?, role.inspect
      assert grant.errors.of_kind?(:role, :inclusion)
      assert_nil grant.library_role
    end
  end

  test "a membership of another library is refused" do
    other_library = create_library!(name: "Grant Elsewhere", owner: create_user!("other"))
    elsewhere = add_member!(other_library, @membership.user, role: LibraryRole::CUSTOM)
    foreign = @library.library_grants.new(library_membership: elsewhere, folder: @folder, role: "viewer")

    assert_not foreign.valid?
    assert foreign.errors.of_kind?(:library_membership, :invalid)
  end

  test "a folder from another library is refused" do
    other = create_library!(name: "Grant Elsewhere", owner: create_user!("other")).folders.create!(name: "Elsewhere")
    grant = @library.library_grants.new(library_membership: @membership, folder: other, role: "viewer")

    assert_not grant.valid?
    assert grant.errors.of_kind?(:folder, :invalid)
  end

  test "one grant per member per folder" do
    @library.library_grants.create!(library_membership: @membership, folder: @folder, role: "viewer")
    duplicate = @library.library_grants.new(library_membership: @membership, folder: @folder, role: "editor")

    assert_not duplicate.valid?
    assert duplicate.errors.of_kind?(:library_membership_id, :taken)

    second = @library.folders.create!(name: "Second engagement")
    assert @library.library_grants.new(library_membership: @membership, folder: second, role: "editor").valid?
  end

  test "any member may hold one, whatever their library role" do
    viewer = add_member!(@library, create_user!("viewer"), role: "viewer")
    admin = LibraryMembership.find_by!(library: @library, user: @owner)

    assert @library.library_grants.new(library_membership: viewer, folder: @folder, role: "editor").valid?
    assert @library.library_grants.new(library_membership: admin, folder: @folder, role: "viewer").valid?
  end

  test "a grant goes with its membership and with its folder" do
    second = @library.folders.create!(name: "Second engagement")
    @library.library_grants.create!(library_membership: @membership, folder: @folder, role: "viewer")
    @library.library_grants.create!(library_membership: @membership, folder: second, role: "viewer")

    assert_difference -> { @library.library_grants.count }, -1 do
      second.destroy!
    end
    assert_difference -> { @library.library_grants.count }, -1 do
      @membership.destroy!
    end
  end

  # The request's memo of grants (EffectiveRole::Grants) never outlives a write.
  test "writing or removing a grant is answered within the same request" do
    person = @membership.user
    assert_not ContentAccess.for(person, @folder).viewable?

    grant = @library.library_grants.create!(library_membership: @membership, folder: @folder, role: "viewer")
    assert ContentAccess.for(person, @folder).read_only?

    grant.update!(role: "editor")
    assert ContentAccess.for(person, @folder).role_permits?(:edit)

    grant.destroy!
    assert_not ContentAccess.for(person, @folder).viewable?
  end
end
