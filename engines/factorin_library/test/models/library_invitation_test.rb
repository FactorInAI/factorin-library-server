# frozen_string_literal: true

require "test_helper"

# An invitation to a library (LibraryInvitation): whom it asks and with what
# role and folders, when it lapses, and what accepting it makes.
class LibraryInvitationTest < ActiveSupport::TestCase
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Study", owner: @admin)
    @shelf = create_folder!(library: @library, name: "Shelf")
  end

  def build(**attributes)
    LibraryInvitation.new({library: @library, invited_by: @admin, name: "Ada", email: email_for("ada")}.merge(attributes))
  end

  test "it has a token, a normalized email and the default role" do
    invitation = build(email: "  Ada@Example.COM ")
    invitation.save!

    assert invitation.token.present?
    assert_equal invitation.token, invitation.to_param
    assert_equal "ada@example.com", invitation.email
    assert_equal LibraryRole::DEFAULT, invitation.role
  end

  # The link sent to the old address opens nothing once the email changes.
  test "a new email gets a new token" do
    invitation = build
    invitation.save!
    token = invitation.token

    invitation.update!(name: "Ada L.")
    assert_equal token, invitation.token

    invitation.update!(email: email_for("grace"))
    assert_not_equal token, invitation.token
  end

  test "a name, a real email and a known role are required" do
    assert build(name: "").invalid?
    assert build(email: "nobody").invalid?
    assert build(role: "owner").invalid?
  end

  test "one library asks one address once" do
    build(email: "twice@example.com").save!

    duplicate = build(email: "TWICE@example.com")
    assert duplicate.invalid?
    assert duplicate.errors.of_kind?(:email, :taken)
    assert create_library!(name: "Other", owner: @admin).then { build(library: it, email: "twice@example.com") }.valid?
  end

  test "somebody already a member is not invited" do
    member = create_user!("member")
    add_member!(@library, member)

    invitation = build(email: member.email)
    assert invitation.invalid?
    assert invitation.errors.of_kind?(:email, :already_a_member)
  end

  test "its folders are the form's rows, and must be this library's with a role a folder takes" do
    invitation = build(role: "custom", grants: {"0" => {folder_id: @shelf.id, role: "editor"}, "1" => {folder_id: ""}})
    assert_equal [{"folder_id" => @shelf.id, "role" => "editor"}], invitation.folder_grants
    assert invitation.valid?

    foreign = create_folder!(library: create_library!(name: "Other", owner: @admin), name: "Foreign")
    assert build(grants: [{folder_id: foreign.id, role: "viewer"}]).invalid?
    assert build(grants: [{folder_id: @shelf.id, role: "admin"}]).invalid?
  end

  test "it lapses a week after it was last sent, and sending it again revives it" do
    invitation = travel_to(8.days.ago) { build.tap(&:save!) }
    assert invitation.expired?
    assert_not LibraryInvitation.pending.exists?(invitation.id)

    invitation.deliver
    assert_not invitation.reload.expired?
    assert LibraryInvitation.pending.exists?(invitation.id)
  end

  test "accepting makes the membership and its folders, and deletes the invitation" do
    invitation = build(role: "custom", grants: [{folder_id: @shelf.id, role: "member"}]).tap(&:save!)
    user = create_user!("invitee")

    membership = invitation.accept!(user)

    assert_equal [@library, user, "custom"], [membership.library, membership.user, membership.role]
    assert_equal [[@shelf.id, "member"]], membership.library_grants.map { [it.folder_id, it.role] }
    assert_not LibraryInvitation.exists?(invitation.id)
  end

  test "accepting only ever adds: a higher role or grant already held is kept" do
    user = create_user!("member")
    grant = grant!(user, @shelf, role: "member", library_role: "editor")
    invitation = build(role: "viewer", grants: [{folder_id: @shelf.id, role: "viewer"}]).tap(&:save!)

    membership = invitation.accept!(user)

    assert_equal "editor", membership.reload.role
    assert_equal "member", grant.reload.role
  end

  test "a folder archived since it was invited to is skipped" do
    invitation = build(role: "custom", grants: [{folder_id: @shelf.id, role: "viewer"}]).tap(&:save!)
    @shelf.update_columns(is_archived: true)

    membership = invitation.accept!(create_user!("late"))

    assert_empty membership.library_grants
  end
end
