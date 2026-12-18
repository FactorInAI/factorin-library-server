require "test_helper"

# A membership of a library and its rung on LibraryRole's ladder:
# viewer < editor < member < admin.
class LibraryMembershipTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Membership Orchard", owner: @owner)
  end

  test "defaults to the member role" do
    assert_equal "member", LibraryMembership.new.role
  end

  test "its only active role is its rung" do
    assert_equal [:member], LibraryMembership.new.active_roles
    assert_equal [:viewer], LibraryMembership.new(role: "viewer").active_roles
  end

  test "admin is the rung that manages the library" do
    assert LibraryMembership.new(role: "admin").admin?
    %w[viewer editor member].each { assert_not LibraryMembership.new(role: it).admin? }
  end

  test "the last admin keeps the rung, and one of two gives it up" do
    owner = @library.library_memberships.find_by!(user: @owner)

    assert_not owner.update(role: "member")
    assert owner.errors.added?(:role, :last_admin)

    add_member!(@library, create_user!("second"), role: "admin")
    assert owner.reload.update(role: "member")
  end

  test "the last admin is not removed, and goes with the library" do
    owner = @library.library_memberships.find_by!(user: @owner)

    assert_not owner.destroy
    assert owner.errors.added?(:base, :last_admin)

    assert_difference -> { LibraryMembership.count }, -1 do
      @library.destroy!
    end
  end

  test "library_role answers for the rung" do
    assert_equal LibraryRole.new("editor"), LibraryMembership.new(role: "editor").library_role
    assert_not LibraryMembership.new(role: "viewer").library_role.manages?
  end

  test "rejects an unknown role" do
    membership = LibraryMembership.new(library: @library, user: create_user!("stranger"), role: "owner")
    assert_not membership.valid?
    assert_nil membership.library_role
  end

  test "one membership per person per library" do
    member = add_member!(@library, create_user!("member")).user
    duplicate = LibraryMembership.new(library: @library, user: member)
    assert_not duplicate.valid?
  end

  test "the admin and with_role scopes read the rung" do
    admin = LibraryMembership.find_by!(library: @library, user: @owner)
    regular = add_member!(@library, create_user!("member"))
    assert_includes LibraryMembership.admin, admin
    assert_not_includes LibraryMembership.admin, regular
    assert_includes LibraryMembership.with_role(:member), regular
  end
end
