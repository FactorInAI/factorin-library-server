require "test_helper"
require "rake"

# How an administrator provisions a server with no sign-up
# (lib/tasks/library_server.rake): a library with its admin's login, the
# login's password, and a token for that login, printed once.
class ProvisioningTasksTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("library_server:token")
  end

  def run_task(name, *args)
    task = Rake::Task[name]
    task.reenable
    out, = capture_io { task.invoke(*args) }
    out.strip
  end

  test "a library is made with its admin's login, and a token for that login reaches it" do
    email = email_for("provisioned")
    said = run_task("library_server:library", "Field notes", email)

    user = User.find_by!(email: email)
    library = Library.find_by!(name: "Field notes")
    assert_includes library.admins, user
    assert_includes said, library.slug

    secret = run_task("library_server:token", email)
    token = AccessToken.authenticate(secret)
    assert_equal user, token.user
    assert token.can?("content:write")
  end

  test "a token carries the scopes it is asked for, and none that this server lacks" do
    email = email_for("reader")
    token = AccessToken.authenticate(run_task("library_server:token", email, "content:read"))
    assert token.can?("content:read")
    refute token.can?("content:write")

    assert_raises(SystemExit) { capture_io { Rake::Task["library_server:token"].tap(&:reenable).invoke(email, "runs:write") } }
  end

  test "a login's password is set from standard input, and signs it in" do
    email = email_for("signer")
    run_task("library_server:library", "Signed", email)

    $stdin = StringIO.new("correct horse battery\n")
    said = run_task("library_server:password", email)

    assert_includes said, email
    assert_equal User.find_by!(email: email), User.authenticate_by(email: email, password: "correct horse battery")
  ensure
    $stdin = STDIN
  end

  test "an empty password is refused" do
    $stdin = StringIO.new("\n")
    assert_raises(SystemExit) { capture_io { Rake::Task["library_server:password"].tap(&:reenable).invoke(email_for("empty")) } }
  ensure
    $stdin = STDIN
  end
end
