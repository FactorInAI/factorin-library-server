require "test_helper"

# Signing up (RegistrationsController), which only an invitation opens: the
# login takes the invitation's email, signs in at once and goes back to the
# invitation to accept it. Nothing else makes a login here but an
# administrator.
class RegistrationsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Workshop", owner: @admin)
    @invitation = LibraryInvitation.create!(library: @library, invited_by: @admin, name: "Ada", email: email_for("ada"))
  end

  test "an invitee signs up, signs in, and accepts the invitation" do
    get signup_path(invitation: @invitation.token)
    assert_response :success
    assert_select "input[name='user[email]'][value=?][disabled]", @invitation.email

    post signup_path(invitation: @invitation.token),
      params: {user: {name: "Ada", password: "a long enough password", password_confirmation: "a long enough password"}}

    assert_redirected_to invitation_path(@invitation.token)
    user = User.find_by!(email: @invitation.email)

    post accept_invitation_path(@invitation.token)
    assert_redirected_to library_root_path(@library.slug)
    assert_equal "member", @library.library_memberships.find_by!(user: user).role
  end

  test "the login takes the invitation's email, whatever the form says" do
    post signup_path(invitation: @invitation.token),
      params: {user: {name: "Ada", email: "someone-else@example.com", password: "a long enough password", password_confirmation: "a long enough password"}}

    assert User.exists?(email: @invitation.email)
    assert_not User.exists?(email: "someone-else@example.com")
  end

  test "a short or mismatched password is refused" do
    post signup_path(invitation: @invitation.token), params: {user: {name: "Ada", password: "short", password_confirmation: "short"}}
    assert_response :unprocessable_content

    post signup_path(invitation: @invitation.token),
      params: {user: {name: "Ada", password: "a long enough password", password_confirmation: "a different password"}}
    assert_response :unprocessable_content
    assert_not User.exists?(email: @invitation.email)
  end

  test "without a pending invitation there is no sign-up" do
    get signup_path
    assert_redirected_to login_path

    get signup_path(invitation: "not-a-token")
    assert_redirected_to login_path

    @invitation.update_columns(updated_at: LibraryInvitation::EXPIRES_IN.ago - 1.hour)
    get signup_path(invitation: @invitation.token)
    assert_redirected_to login_path
  end

  test "an email that already has a login signs in instead" do
    create_login!(email: @invitation.email)

    get signup_path(invitation: @invitation.token)

    assert_redirected_to login_path(email: @invitation.email)
  end

  test "an invitee who signs in instead comes back to the invitation" do
    user = create_login!(email: @invitation.email)
    get signup_path(invitation: @invitation.token)

    sign_in(user)

    assert_redirected_to invitation_url(@invitation.token)
  end
end
