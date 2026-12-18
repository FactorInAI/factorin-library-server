# frozen_string_literal: true

require "test_helper"

# RoleGuard, the one place a write asks the actor's role.
class RoleGuardTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Guarded", owner: @owner)
    @person = create_user!("person")

    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, parent: @tasks, name: "open")
    @task = create_note!(library: @library, folder: @open, name: "Test Task One.md", user: @owner).item
    @skill = create_folder!(library: @library, name: "github-search", kind: "skill")
    @note = create_note!(library: @library, name: "Test Note One.md", user: @owner).item
  end

  def join_as(role) = add_member!(@library, @person, role: role)

  test "a member's role must reach the action" do
    join_as("editor")

    assert_nothing_raised { RoleGuard.authorize!(@library, :edit, actor: @person) }
    error = assert_raises(RoleGuard::Refused) { RoleGuard.authorize!(@library, :archive, actor: @person) }
    assert_match "editor role, which can't archive", error.message
  end

  # A forgotten actor is a mistake, not a system write.
  test "the actor must be said" do
    join_as("viewer")

    assert_raises(ArgumentError) { RoleGuard.authorize!(@library, :edit) }
  end

  # A sync, a seed or a job acts for nobody, and says so.
  test "a nil actor passes" do
    assert_nothing_raised { RoleGuard.authorize!(@library, :delete, actor: nil) }
  end

  test "a person with no membership is refused" do
    error = assert_raises(RoleGuard::Refused) { RoleGuard.authorize!(@library, :edit, actor: @person) }
    assert_match "has no membership for this user", error.message
    assert_raises(RoleGuard::Refused) { RoleGuard.authorize!(@library, :edit, actor: @person, record: @tasks) }
  end

  # ── With a record: the effective role on what is written ────────────────

  test "a viewer with an editor grant writes inside the folder and nowhere else" do
    join_as("viewer")
    grant!(@person, @tasks, role: "editor")

    assert_nothing_raised { RoleGuard.authorize!(@library, :edit, actor: @person, record: @tasks) }
    assert_nothing_raised { RoleGuard.authorize!(@library, :create, actor: @person, record: @open) }
    assert_nothing_raised { RoleGuard.authorize!(@library, :edit, actor: @person, record: @task) }

    error = assert_raises(RoleGuard::Refused) do
      RoleGuard.authorize!(@library, :edit, actor: @person, record: @skill)
    end
    assert_match "viewer role in #{@skill.path}, which can't change content", error.message
    assert_raises(RoleGuard::Refused) { RoleGuard.authorize!(@library, :edit, actor: @person, record: @note) }
    assert_raises(RoleGuard::Refused) { RoleGuard.authorize!(@library, :create, actor: @person) }
  end

  test "an editor grant does not archive" do
    join_as("viewer")
    grant!(@person, @tasks, role: "editor")

    error = assert_raises(RoleGuard::Refused) do
      RoleGuard.authorize!(@library, :archive, actor: @person, record: @task)
    end
    assert_match "editor role", error.message
    assert_match "which can't archive", error.message
  end

  test "a member grant archives inside the folder" do
    grant!(@person, @tasks, role: "member")

    assert_nothing_raised { RoleGuard.authorize!(@library, :archive, actor: @person, record: @task) }
    assert_raises(RoleGuard::Refused) { RoleGuard.authorize!(@library, :archive, actor: @person, record: @skill) }
  end

  test "a custom member is refused without a grant, and library-wide with one" do
    join_as("custom")

    error = assert_raises(RoleGuard::Refused) do
      RoleGuard.authorize!(@library, :edit, actor: @person, record: @tasks)
    end
    assert_match "custom role", error.message

    grant!(@person, @tasks, role: "editor")
    assert_nothing_raised { RoleGuard.authorize!(@library, :edit, actor: @person, record: @tasks) }
    assert_raises(RoleGuard::Refused) { RoleGuard.authorize!(@library, :edit, actor: @person) }
  end

  test "a grant below the library role lowers nothing" do
    join_as("member")
    grant!(@person, @tasks, role: "viewer")

    assert_nothing_raised { RoleGuard.authorize!(@library, :archive, actor: @person, record: @task) }
  end

  # Not a StandardError, so a controller's blanket rescue cannot swallow it.
  test "a refusal escapes a blanket rescue" do
    join_as("viewer")

    assert_raises(RoleGuard::Refused) do
      RoleGuard.authorize!(@library, :edit, actor: @person)
    rescue
      flunk "a refusal must not be a StandardError"
    end
  end
end
