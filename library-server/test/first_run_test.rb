require "test_helper"

# The first-run page (FirstRunsController): while the server has no login,
# "/" and the sign-in page send everyone to it; it makes the server's admin
# and its first library and signs in; then it is gone.
class FirstRunTest < ActionDispatch::IntegrationTest
  PASSWORD = "a long enough password"

  def first_run(**overrides)
    post first_run_path, params: {first_run: {name: "Ada", email: "ada@example.com", password: PASSWORD,
                                              password_confirmation: PASSWORD, library_name: "Notes"}.merge(overrides)}
  end

  test "a server with no login sends / and the sign-in page to the first run" do
    get root_path
    assert_redirected_to first_run_path
    get login_path
    assert_redirected_to first_run_path

    get first_run_path
    assert_response :success
    assert_select "form[action=?] input[name='first_run[library_name]']", first_run_path
  end

  test "it makes the admin and the first library, and signs in" do
    first_run
    user = User.find_by!(email: "ada@example.com")
    library = Library.find_by!(name: "Notes")

    assert user.admin?
    assert_includes library.admins, user
    assert_redirected_to library_root_path(library.slug)
    assert_equal 1, user.sessions.count
  end

  test "a short password or a mismatch is shown, and nothing is made" do
    first_run(password: "short", password_confirmation: "short")
    assert_response :unprocessable_content
    first_run(password_confirmation: "something else entirely")
    assert_response :unprocessable_content

    assert_not User.exists?
    assert_not Library.exists?(name: "Notes")
  end

  test "once there is a login, the page is gone" do
    create_user!
    get first_run_path
    assert_redirected_to root_path

    first_run
    assert_redirected_to root_path
    assert_not User.exists?(email: "ada@example.com")
  end
end
