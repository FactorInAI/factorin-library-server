# frozen_string_literal: true

require "test_helper"

# A member's role on one record: their library role, raised by every grant on
# the record's folder or a folder above it. A grant raises and never lowers.
class EffectiveRoleTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Effective Orchard", owner: @owner)
    @person = create_user!("person") # no membership of @library until a test makes one
    assert_nil LibraryRole.for(@person, @library)

    @clients = Folder.create!(library: @library, name: "Clients")
    @acme = Folder.create!(library: @library, parent: @clients, name: "Acme")
    @notes = Folder.create!(library: @library, parent: @acme, name: "Notes")
    @other = Folder.create!(library: @library, parent: @clients, name: "Other")
    @item = ContentItem.create!(library: @library, folder: @notes, kind: "note", name: "shared.md")
    @loose = ContentItem.create!(library: @library, folder: nil, kind: "note", name: "loose.md")
  end

  test "somebody who is not a member has no role anywhere" do
    effective = EffectiveRole.for(@person, @library)

    refute effective.member?
    refute effective.whole?
    assert_nil effective.library_role
    assert_nil effective.on(@notes)
    assert_nil effective.on(@item)
    assert_nil effective.on(nil)
    assert_empty effective.grants
    assert_empty effective.granted_folder_ids(:view)
    assert_nil EffectiveRole.for(nil, @library).on(@notes)
  end

  test "a member with no grant has their library role everywhere" do
    join_as("editor")
    effective = EffectiveRole.for(@person, @library)

    assert effective.member?
    assert effective.whole?
    [@clients, @notes, @item, @loose, nil].each { assert_equal role("editor"), effective.on(it) }
  end

  test "a custom member with no grant has a role that permits nothing" do
    join_custom!(@person)
    effective = EffectiveRole.for(@person, @library)

    assert effective.member?
    refute effective.whole?
    assert_equal role("custom"), effective.on(@notes)
    ContentAccess.action_effects.each_key { refute effective.on(@item).permits?(it), "custom must not permit #{it}" }
  end

  test "a grant raises the role on its folder and everything under it" do
    join_as("viewer")
    grant_on!(@acme, "editor")
    effective = EffectiveRole.for(@person, @library)

    assert_equal role("editor"), effective.on(@acme)
    assert_equal role("editor"), effective.on(@notes)
    assert_equal role("editor"), effective.on(@item)
  end

  test "a grant reaches neither up nor sideways" do
    join_as("viewer")
    grant_on!(@acme, "editor")
    effective = EffectiveRole.for(@person, @library)

    assert_equal role("viewer"), effective.on(@clients)
    assert_equal role("viewer"), effective.on(@other)
  end

  test "a grant never lowers the library role" do
    join_as("member")
    grant_on!(@acme, "viewer")

    assert_equal role("member"), EffectiveRole.for(@person, @library).on(@item)
  end

  test "the highest of the library role and every grant on the way up wins" do
    join_as("viewer")
    grant_on!(@clients, "editor")
    grant_on!(@notes, "member")
    effective = EffectiveRole.for(@person, @library)

    assert_equal role("editor"), effective.on(@acme)
    assert_equal role("member"), effective.on(@notes), "a nearer, higher grant raises again"
    assert_equal role("member"), effective.on(@item)
  end

  test "a nearer lower grant does not lower a farther higher one" do
    join_custom!(@person)
    grant_on!(@clients, "member")
    grant_on!(@notes, "viewer")
    effective = EffectiveRole.for(@person, @library)

    assert_equal role("member"), effective.on(@notes)
    assert_equal role("member"), effective.on(@item)
  end

  # Nothing a grant could sit on: the library role alone answers.
  test "an item at the library root, and no record at all, ask the library role" do
    join_custom!(@person)
    grant_on!(@clients, "member")
    effective = EffectiveRole.for(@person, @library)

    assert_equal role("custom"), effective.on(@loose)
    assert_equal role("custom"), effective.on(nil)
  end

  test "a facade answers as the row beneath it" do
    join_custom!(@person)
    grant_on!(@notes, "editor")
    facade = ContentKind[@item.kind].facade_class.new(@item)

    assert_equal role("editor"), EffectiveRole.for(@person, @library).on(facade)
  end

  test "a grant is one person's, in one library" do
    join_custom!(@person)
    grant_on!(@notes, "editor")
    other = create_user!("other")
    join_custom!(other)
    elsewhere = create_library!(name: "Effective Elsewhere", owner: @owner)

    assert_equal role("custom"), EffectiveRole.for(other, @library).on(@notes)
    assert_nil EffectiveRole.for(@person, elsewhere).on(@notes)
  end

  test "granted_folder_ids are the granted folders whose role reaches the action" do
    join_custom!(@person)
    grant_on!(@clients, "viewer")
    grant_on!(@notes, "editor")
    effective = EffectiveRole.for(@person, @library)

    assert_equal [@clients.id, @notes.id].sort, effective.granted_folder_ids(:view).sort
    assert_equal [@notes.id], effective.granted_folder_ids(:edit)
    assert_empty effective.granted_folder_ids(:archive)
  end

  # The grants are loaded once per request; writing one forgets them.
  test "a grant written or removed is answered at once" do
    join_custom!(@person)
    assert_equal role("custom"), EffectiveRole.for(@person, @library).on(@notes)

    grant = grant_on!(@notes, "viewer")
    assert_equal role("viewer"), EffectiveRole.for(@person, @library).on(@notes)

    grant.update!(role: "editor")
    assert_equal role("editor"), EffectiveRole.for(@person, @library).on(@notes)

    grant.destroy!
    assert_equal role("custom"), EffectiveRole.for(@person, @library).on(@notes)
  end

  test "on asks the record's own library" do
    join_as("viewer")
    grant_on!(@notes, "editor")

    assert_equal role("editor"), EffectiveRole.on(@person, @item)
    assert_equal role("viewer"), EffectiveRole.on(@person, @other)
    assert_nil EffectiveRole.on(create_user!("stranger"), @item)
  end

  private

  def join_as(name) = @library.library_memberships.create!(user: @person, role: name)

  def join_custom!(user) = add_member!(@library, user, role: LibraryRole::CUSTOM)

  # A grant for @person, whose membership is custom unless a test made another.
  def grant_on!(folder, name) = grant!(@person, folder, role: name)

  def role(name) = LibraryRole.new(name)
end
