# frozen_string_literal: true

require "test_helper"

# Inviting people to a library, and an invitation's own page
# (InvitationsController), as each host serves them: an admin invites with
# folders, sends again, edits and cancels; the invitee accepts signed in, or
# is offered the host's sign-in and sign-up; a member and a custom member are
# refused the admin's pages. What a host adds (a refusal, a notice on the form)
# is its own tests'.
class InvitationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Reading room", owner: @admin)
    @shelf = create_folder!(library: @library, name: "Shelf")
  end

  # Runs the block on a host that does, or does not, send email.
  def sending_mail(sends)
    saved = FactorinLibrary.config.instance_variable_get(:@sends_mail)
    FactorinLibrary.config.sends_mail = sends
    yield
  ensure
    FactorinLibrary.config.sends_mail = saved
  end

  def assert_refused
    assert_includes [302, 303, 404], response.status, "expected a refusal, got #{response.status}"
  end

  def invite!(**attributes)
    LibraryInvitation.create!({library: @library, invited_by: @admin, name: "Ada", email: email_for("ada")}.merge(attributes))
  end

  def invitation_params(name: "Ada", email: email_for("ada"), role: "member", grants: nil)
    params = {invitation: {name: name, email: email, role: role}}
    if grants
      params[:invitation][:grants_drawn] = "1"
      params[:invitation][:grants] = grants.each_with_index.to_h { |(folder, folder_role), index| [index.to_s, {folder_id: folder.id, role: folder_role}] }
    end
    params
  end

  # ── An admin's ───────────────────────────────────────────────────────────

  test "an admin invites somebody to part of the library, and the link is mailed" do
    sign_in @admin
    get new_library_invitation_path(@library.slug, folder_id: @shelf.id)
    assert_response :success
    assert_select "form[data-invitation-form] input[name='invitation[email]']"
    assert_select "[data-folder-grants]"

    email = email_for("ada")
    sending_mail(true) do
      assert_enqueued_emails 1 do
        post library_invitations_path(@library.slug), params: invitation_params(email: email, role: "custom", grants: [[@shelf, "editor"]])
      end
    end

    assert_redirected_to library_members_path(@library.slug)
    invitation = LibraryInvitation.find_by!(library: @library, email: email)
    assert_equal ["custom", @admin], [invitation.role, invitation.invited_by]
    assert_equal [{"folder_id" => @shelf.id, "role" => "editor"}], invitation.folder_grants
  end

  test "on a host that sends no email, the form and the notice say the link is handed over, and nothing is resent" do
    saved = FactorinLibrary.config.instance_variable_get(:@sends_mail)
    FactorinLibrary.config.sends_mail = false
    invite!(email: email_for("bea"))
    sign_in @admin

    get new_library_invitation_path(@library.slug)
    assert_includes response.body, "copy their link from the list of people"
    assert_not_includes response.body, "They get an email"

    email = email_for("ada")
    assert_no_enqueued_emails do
      post library_invitations_path(@library.slug), params: invitation_params(email: email)
    end
    assert_equal "Invitation made for #{email}. Copy its link and send it to them.", flash[:notice]

    get library_members_path(@library.slug)
    assert_select "button", text: "Resend", count: 0
    assert_select "button", text: "Copy link"
  ensure
    FactorinLibrary.config.sends_mail = saved
  end

  test "on a host that sends email, the form says so and an invitation can be resent" do
    saved = FactorinLibrary.config.instance_variable_get(:@sends_mail)
    FactorinLibrary.config.sends_mail = true
    invite!
    sign_in @admin

    get new_library_invitation_path(@library.slug)
    assert_includes response.body, "They get an email"

    get library_members_path(@library.slug)
    assert_select "button", text: "Resend"
  ensure
    FactorinLibrary.config.sends_mail = saved
  end

  test "an invitation that does not save draws the form again" do
    sign_in @admin

    assert_no_difference -> { LibraryInvitation.count } do
      post library_invitations_path(@library.slug), params: invitation_params(email: "not an email")
    end
    assert_response :unprocessable_content
  end

  test "an admin sends an invitation again, which starts its time again" do
    invitation = travel_to(6.days.ago) { invite! }
    sign_in @admin

    sending_mail(true) do
      assert_enqueued_emails 1 do
        post resend_library_invitation_path(@library.slug, invitation)
      end
    end

    assert_redirected_to library_members_path(@library.slug)
    assert_operator invitation.reload.updated_at, :>, 1.minute.ago
  end

  test "an admin edits an invitation's role and folders" do
    invitation = invite!(role: "member")
    sign_in @admin

    get edit_library_invitation_path(@library.slug, invitation)
    assert_response :success

    patch library_invitation_path(@library.slug, invitation),
      params: invitation_params(email: invitation.email, role: "custom", grants: [[@shelf, "viewer"]])

    assert_redirected_to library_members_path(@library.slug)
    assert_equal "custom", invitation.reload.role
    assert_equal [@shelf.id], invitation.folder_grants.map { it["folder_id"] }
  end

  test "an admin cancels an invitation, and its link stops working" do
    invitation = invite!
    sign_in @admin

    delete library_invitation_path(@library.slug, invitation)

    assert_redirected_to library_members_path(@library.slug)
    assert_not LibraryInvitation.exists?(invitation.id)

    get invitation_path(invitation.token)
    assert_response :redirect
  end

  test "a member is refused each admin page" do
    member = create_user!("member")
    add_member!(@library, member, role: "member")
    invitation = invite!
    sign_in member

    get new_library_invitation_path(@library.slug)
    assert_refused
    assert_no_difference -> { LibraryInvitation.count } do
      post library_invitations_path(@library.slug), params: invitation_params
    end
    assert_refused
    get edit_library_invitation_path(@library.slug, invitation)
    assert_refused
    post resend_library_invitation_path(@library.slug, invitation)
    assert_refused
    delete library_invitation_path(@library.slug, invitation)
    assert_refused
    assert LibraryInvitation.exists?(invitation.id)
  end

  test "a custom member is refused each admin page" do
    custom = create_user!("custom")
    grant!(custom, @shelf, role: "member")
    invitation = invite!
    sign_in custom

    get new_library_invitation_path(@library.slug)
    assert_refused
    assert_no_difference -> { LibraryInvitation.count } do
      post library_invitations_path(@library.slug), params: invitation_params
    end
    assert_refused
    delete library_invitation_path(@library.slug, invitation)
    assert_refused
    assert LibraryInvitation.exists?(invitation.id)
  end

  # ── The invitee's ────────────────────────────────────────────────────────

  test "an invitee signed in accepts, joins with the role and folders, and lands in the library" do
    invitation = invite!(role: "custom", grants: [{folder_id: @shelf.id, role: "editor"}])
    invitee = create_user!("invitee")
    sign_in invitee

    get invitation_path(invitation.token)
    assert_response :success
    assert_select "[data-invitation-page] form[action=?]", accept_invitation_path(invitation.token)

    post accept_invitation_path(invitation.token)

    assert_redirected_to library_root_path(@library.slug)
    membership = @library.library_memberships.find_by!(user: invitee)
    assert_equal "custom", membership.role
    assert_equal [[@shelf.id, "editor"]], membership.library_grants.map { [it.folder_id, it.role] }
    assert_not LibraryInvitation.exists?(invitation.id)
  end

  test "accepting never lowers what a member already holds" do
    member = create_user!("member")
    membership = add_member!(@library, member, role: "editor")
    invitation = invite!(email: email_for("again"), role: "viewer")
    sign_in member

    post accept_invitation_path(invitation.token)

    assert_equal "editor", membership.reload.role
  end

  test "a visitor is offered the host's sign-in, which comes back to the invitation" do
    invitation = invite!

    get invitation_path(invitation.token)
    assert_response :success
    assert_select "[data-invitation-page]", text: /Reading room/
    assert_select "a[href=?]", sign_in_invitation_path(invitation.token)
    # The host routes `signup`, which the page offers with the token.
    assert_select "a[href=?]", signup_path(invitation: invitation.token)

    get sign_in_invitation_path(invitation.token)
    assert_redirected_to sign_in_page_path

    invitee = create_user!("invitee")
    sign_in invitee
    get sign_in_invitation_path(invitation.token)
    assert_redirected_to invitation_path(invitation.token)
  end

  test "a visitor cannot accept" do
    invitation = invite!

    post accept_invitation_path(invitation.token)

    assert_response :redirect
    assert LibraryInvitation.exists?(invitation.id)
  end

  test "an invitee declines" do
    invitation = invite!
    sign_in create_user!("invitee")

    delete invitation_path(invitation.token)

    assert_response :see_other
    assert_not LibraryInvitation.exists?(invitation.id)
  end

  test "a lapsed invitation is not offered" do
    invitation = travel_to(LibraryInvitation::EXPIRES_IN.ago - 1.hour) { invite! }
    sign_in create_user!("late")

    get invitation_path(invitation.token)
    assert_response :redirect

    post accept_invitation_path(invitation.token)
    assert_response :redirect
    assert LibraryInvitation.exists?(invitation.id)
  end
end
