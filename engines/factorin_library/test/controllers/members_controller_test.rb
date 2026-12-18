# frozen_string_literal: true

require "test_helper"

# A library's People page and a member's form (MembersController), as each
# host serves them: an admin changes a member's role, gives and takes away
# their folders, and removes them; every member whose role reaches the whole
# library reads the list; anybody else is refused. What a host adds to a row
# or to the form is its own tests'.
class MembersControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Common room", owner: @admin)
    @member = create_user!("member")
    @membership = add_member!(@library, @member, role: "member")
    @shelf = create_folder!(library: @library, name: "Shelf")
  end

  # A refusal is the 404 a stranger gets, or, for a page about a library
  # the person reaches none of, wherever the host sends them instead.
  def assert_refused
    assert_includes [302, 303, 404], response.status, "expected a refusal, got #{response.status}"
  end

  def membership_params(role: nil, grants: nil, **extra)
    params = {membership: extra}
    params[:membership][:role] = role if role
    if grants
      params[:membership][:grants_drawn] = "1"
      params[:membership][:grants] = grants.each_with_index.to_h { |(folder, folder_role), index| [index.to_s, {folder_id: folder.id, role: folder_role}] }
    end
    params
  end

  # ── The list ─────────────────────────────────────────────────────────────

  test "the list shows every member with their role and folders, and an admin the way to edit and invite" do
    grant!(@member, @shelf, role: "editor")
    sign_in @admin

    get library_members_path(@library.slug)

    assert_response :success
    assert_select "tr[data-member=?]", @membership.id do
      assert_select "[data-member-roles]", text: /Member/
      assert_select "[data-member-folder-list]", text: /Shelf/
    end
    assert_select "a[data-edit-member=?][href=?]", @membership.id, edit_library_member_path(@library.slug, @membership)
    assert_select "a[data-invite][href=?]", new_library_invitation_path(@library.slug)
  end

  test "a member reads the list and is offered no edit or invite" do
    sign_in @member

    get library_members_path(@library.slug)

    assert_response :success
    assert_select "tr[data-member]", minimum: 2
    assert_select "a[data-edit-member]", count: 0
    assert_select "a[data-invite]", count: 0
  end

  test "a custom member is not shown who else is in the library" do
    custom = create_user!("custom")
    grant!(custom, @shelf)
    sign_in custom

    get library_members_path(@library.slug)

    assert_refused
    assert_select "tr[data-member]", count: 0
  end

  test "pending invitations are listed with their role and folders" do
    invitation = LibraryInvitation.create!(library: @library, invited_by: @admin, name: "Ada", email: email_for("ada"),
      role: "custom", grants: [{folder_id: @shelf.id, role: "viewer"}])
    sign_in @admin

    get library_members_path(@library.slug)

    assert_select "tr[data-invitation=?]", invitation.id do
      assert_select "td", text: /Ada/
      assert_select "td", text: /Awaiting response/
      assert_select "[data-member-folder-list]", text: /Shelf/
      # Resend only where the host sends email (InvitationsControllerTest).
      assert_select "form[action=?]", resend_library_invitation_path(@library.slug, invitation),
        count: FactorinLibrary.config.sends_mail? ? 1 : 0
      assert_select "[data-controller=clipboard][data-clipboard-text=?]", invitation_url(invitation)
      assert_select "a[href=?]", edit_library_invitation_path(@library.slug, invitation)
    end
  end

  # ── Changing a member ────────────────────────────────────────────────────

  test "an admin changes a member's role" do
    sign_in @admin

    get edit_library_member_path(@library.slug, @membership)
    assert_response :success
    assert_select "form[data-member-form] select[name='membership[role]']"

    patch library_member_path(@library.slug, @membership), params: membership_params(role: "viewer")

    assert_redirected_to library_members_path(@library.slug)
    assert_equal "viewer", @membership.reload.role
  end

  test "an admin gives a member a folder and takes it away" do
    sign_in @admin

    patch library_member_path(@library.slug, @membership), params: membership_params(role: "custom", grants: [[@shelf, "editor"]])
    assert_redirected_to library_members_path(@library.slug)
    assert_equal "custom", @membership.reload.role
    assert_equal [[@shelf.id, "editor"]], @membership.library_grants.map { [it.folder_id, it.role] }

    patch library_member_path(@library.slug, @membership), params: membership_params(grants: [])
    assert_empty @membership.reload.library_grants
  end

  test "a form that drew no folders leaves the member's folders as they are" do
    grant!(@member, @shelf, role: "editor")
    sign_in @admin

    patch library_member_path(@library.slug, @membership), params: membership_params(role: "editor")

    assert_equal "editor", @membership.reload.role
    assert_equal 1, @membership.library_grants.count
  end

  test "a folder from another library is refused, and the role with it" do
    other = create_library!(name: "Elsewhere", owner: @admin)
    foreign = create_folder!(library: other, name: "Foreign")
    sign_in @admin

    patch library_member_path(@library.slug, @membership), params: membership_params(role: "viewer", grants: [[foreign, "viewer"]])

    assert_response :unprocessable_content
    assert_equal "member", @membership.reload.role
    assert_empty @membership.library_grants
  end

  test "an admin removes a member" do
    sign_in @admin

    assert_difference -> { @library.library_memberships.count }, -1 do
      delete library_member_path(@library.slug, @membership)
    end
    assert_redirected_to library_members_path(@library.slug)
    assert_nil LibraryMembership.find_by(id: @membership.id)
  end

  test "nobody removes themselves" do
    own = @library.library_memberships.find_by!(user: @admin)
    sign_in @admin

    assert_no_difference -> { @library.library_memberships.count } do
      delete library_member_path(@library.slug, own)
    end
    assert_redirected_to library_members_path(@library.slug)
  end

  test "a member is refused each admin page" do
    target = add_member!(@library, create_user!("other"), role: "viewer")
    sign_in @member

    get edit_library_member_path(@library.slug, target)
    assert_refused

    patch library_member_path(@library.slug, target), params: membership_params(role: "admin")
    assert_refused
    assert_equal "viewer", target.reload.role

    delete library_member_path(@library.slug, target)
    assert_refused
    assert LibraryMembership.exists?(target.id)
  end

  test "a custom member is refused each admin page" do
    custom = create_user!("custom")
    grant!(custom, @shelf, role: "member")
    sign_in custom

    get edit_library_member_path(@library.slug, @membership)
    assert_refused

    patch library_member_path(@library.slug, @membership), params: membership_params(role: "viewer")
    assert_refused
    assert_equal "member", @membership.reload.role

    delete library_member_path(@library.slug, @membership)
    assert_refused
    assert LibraryMembership.exists?(@membership.id)
  end

  test "a membership of another library is not found here" do
    other = create_library!(name: "Elsewhere", owner: @admin)
    foreign = add_member!(other, create_user!("foreign"))
    sign_in @admin

    get edit_library_member_path(@library.slug, foreign)
    assert_response :not_found
  end
end
