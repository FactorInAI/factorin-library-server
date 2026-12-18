require "test_helper"

# Resetting a forgotten password (PasswordsController, PasswordsMailer): the
# form emails a link and says the same for an email with no login; the link
# sets a new password once and ends every session the login had.
class PasswordsTest < ActionDispatch::IntegrationTest
  include ActionMailer::TestHelper

  setup { @user = create_user!("forgetful") }

  test "asking emails a link, and says the same for an unknown email" do
    assert_enqueued_emails 1 do
      post passwords_path, params: {email: @user.email.upcase}
    end
    assert_redirected_to login_path

    assert_no_enqueued_emails do
      post passwords_path, params: {email: email_for("nobody")}
    end
    assert_redirected_to login_path
  end

  test "the link sets a new password and ends every session" do
    @user.sessions.create!
    token = @user.password_reset_token

    get edit_password_path(token)
    assert_response :success

    patch password_path(token), params: {password: "a brand new password", password_confirmation: "a brand new password"}
    assert_redirected_to login_path
    assert_equal @user, User.authenticate_by(email: @user.email, password: "a brand new password")
    assert_equal 0, @user.sessions.count

    get edit_password_path(token)
    assert_redirected_to new_password_path
  end

  test "a short or empty password is refused" do
    token = @user.password_reset_token
    patch password_path(token), params: {password: "short", password_confirmation: "short"}
    assert_response :unprocessable_content
    patch password_path(token), params: {password: "", password_confirmation: ""}
    assert_response :unprocessable_content
  end

  test "the email carries the link" do
    mail = PasswordsMailer.reset(@user)
    assert_equal [@user.email], mail.to
    assert_includes mail.text_part.body.to_s, "/passwords/"
  end
end
