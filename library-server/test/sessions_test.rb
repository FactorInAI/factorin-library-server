require "test_helper"

# The sign-in page (SessionsController): a password signs a login in, as a
# session row its cookie names, and returns it to the page it was turned away
# from; signing out ends that session.
class SessionsTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user!("reader")
    @user.update!(password: "correct horse battery")
  end

  test "signing in returns to the page that asked for it" do
    get new_library_path(from: "elsewhere")
    assert_redirected_to login_path

    post session_path, params: {email: @user.email, password: "correct horse battery"}
    assert_redirected_to new_library_url(from: "elsewhere")
  end

  test "signing in with nowhere to return to opens the home page" do
    post session_path, params: {email: @user.email.upcase, password: "correct horse battery"}
    assert_redirected_to root_path
  end

  test "a wrong password and an unknown email are refused alike" do
    post session_path, params: {email: @user.email, password: "wrong"}
    assert_response :unprocessable_content

    post session_path, params: {email: email_for("nobody"), password: "correct horse battery"}
    assert_response :unprocessable_content
    assert_equal 0, @user.sessions.count
  end

  test "signing in makes a session, and signing out ends it on the server" do
    post session_path, params: {email: @user.email, password: "correct horse battery"}
    assert_equal 1, @user.sessions.count

    delete session_path
    assert_redirected_to login_path
    assert_equal 0, @user.sessions.count
    get new_library_path
    assert_redirected_to login_path
  end

  test "the sign-in page links to resetting a password" do
    get login_path
    assert_select "a[href^=?]", new_password_path
  end

  test "the password is filtered from what is logged" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    assert_equal "[FILTERED]", filter.filter("password" => "correct horse battery")["password"]
  end
end
