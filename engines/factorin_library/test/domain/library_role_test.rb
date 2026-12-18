# frozen_string_literal: true

require "test_helper"

# A membership's rung and the ceiling it puts on the effect scale. What a
# host adds to a rung, and the actions it adds to the scale, are each host's
# own and tested there.
class LibraryRoleTest < ActiveSupport::TestCase
  test "each role's ceiling on the effect scale" do
    assert_equal "none", LibraryRole.new("custom").ceiling
    assert_equal "read", LibraryRole.new("viewer").ceiling
    assert_equal "write", LibraryRole.new("editor").ceiling
    assert_equal "destructive", LibraryRole.new("member").ceiling
    assert_equal "destructive", LibraryRole.new("admin").ceiling
  end

  test "a role allows every effect up to its ceiling" do
    editor = LibraryRole.new("editor")
    assert editor.allows?("read")
    assert editor.allows?("write")
    assert_not editor.allows?("destructive")
  end

  # The rung below viewer: a member whose reach is their grants and nothing
  # of the library's own.
  test "custom permits no action and reaches nothing whole" do
    custom = LibraryRole.new("custom")

    assert custom.custom?
    assert_not custom.whole?
    ContentAccess.action_effects.each_key { assert_not custom.permits?(it), "custom must not permit #{it}" }
    LibraryRole::EFFECTS.each { assert_not custom.allows?(it) }
    assert_not custom.manages?
  end

  # A grant carries the rungs that reach content: admin adds only managing the
  # library, which no folder is asked.
  test "every rung from viewer up reaches the whole library, and a grant carries those below admin" do
    %w[viewer editor member admin].each do
      assert LibraryRole.new(it).whole?
      assert_not LibraryRole.new(it).custom?
    end
    assert_equal %w[viewer editor member], LibraryRole::GRANTABLE
  end

  test "max takes the higher rung and ignores nil" do
    assert_equal LibraryRole.new("editor"), LibraryRole.max(LibraryRole.new("custom"), nil, LibraryRole.new("editor"), LibraryRole.new("viewer"))
    assert_nil LibraryRole.max(nil)
  end

  test "only an admin manages the library" do
    assert LibraryRole.new("admin").manages?
    %w[custom viewer editor member].each { assert_not LibraryRole.new(it).manages? }
  end

  # Off the scale is refused, never guessed: an unknown role read as Member
  # would have the destructive ceiling.
  test "an unknown role or effect is refused" do
    assert_raises(ArgumentError) { LibraryRole.new("owner") }
    assert_not LibraryRole.new("member").allows?("publish")
    assert_not LibraryRole.within?("read", "none")
  end

  test "permits? reads an action's effect from the one table" do
    editor = LibraryRole.new("editor")
    assert editor.permits?(:edit)
    assert_not editor.permits?(:archive)
    assert LibraryRole.new("member").permits?(:delete)
  end

  test "min takes the narrowest ceiling and ignores nil" do
    assert_equal "read", LibraryRole.min("destructive", "read")
    assert_equal "none", LibraryRole.min("none", "write")
    assert_equal "write", LibraryRole.min(nil, "write")
  end

  test "for reads the membership's role, nil for a non-member" do
    library = create_library!(name: "Role Orchard", owner: create_user!("owner"))
    membership = add_member!(library, create_user!("member"))
    membership.update!(role: "editor")
    assert_equal LibraryRole.new("editor"), LibraryRole.for(membership.user, membership.library)
    assert_nil LibraryRole.for(create_user!("stranger"), library)
  end
end
