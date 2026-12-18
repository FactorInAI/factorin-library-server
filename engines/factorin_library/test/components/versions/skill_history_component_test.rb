require "test_helper"

module Versions
  # The skill's own ledger: one row per SkillVersion, newest first, the
  # rollback where the viewer may write and the skill is not mirrored, and
  # the commit a synced version was seen at.
  class SkillHistoryComponentTest < ViewComponent::TestCase
    # The ledger is recorded by hand here, as the job would.
    include ActiveJob::TestHelper

    setup do
      @user = create_user!("author")
      @user.update!(name: "Ada Lovelace")
      @library = create_library!(name: "Ledger Orchard", owner: @user)
      @parent = create_folder!(library: @library, name: "vendor")
      @folder = create_skill!(library: @library, name: "ledger", parent: @parent, body: "v1", user: @user)
      SkillVersioner.record!(@folder, source: "editor", user: @user)
      SkillManager.update!(skill_id: @folder.id, body: "v2", user: @user)
      SkillVersioner.record!(@folder, source: "editor", user: @user)
      @skill = Skill.new(@folder.reload)
    end

    # Rollback's path is the skill's page (LibraryPaths), which a page's
    # controller gives its views.
    def render_history(editable: false)
      with_controller_class(SkillsController) do
        render_inline(Versions::SkillHistoryComponent.new(skill: @skill, editable: editable))
      end
    end

    test "versions are listed newest first, each with its files and its author" do
      render_history

      assert_equal [2, 1], Versions::SkillHistoryComponent.new(skill: @skill).versions.map(&:version_number)
      assert_selector "li article", count: 2
      assert_text "Edited via", count: 1
      assert_text "Created via", count: 1
      assert_text "by Ada Lovelace", count: 2
      assert_selector "span[aria-hidden=true]", text: "A", count: 2
      assert_text "1 file", count: 2
    end

    test "an earlier version is offered as a rollback to a viewer who may write, and the current one never" do
      render_history(editable: true)

      assert_selector "button", text: "Roll back to here", visible: :all, count: 1
      assert_selector "span[title='Roll back to v1']", text: "v1"
      assert_selector "span[title='Current version']", text: "v2"
      assert_selector "form[action*='mode=rollback_version'][action*='version_number=1']", visible: :all
    end

    test "a viewer who may not write is offered no rollback" do
      render_history

      assert_no_selector "button", text: "Roll back to here", visible: :all
    end

    # Under a mirror the skill's files are the repository's, and the way
    # back is to move the mirror's ref.
    test "a mirrored skill is never rolled back here, and a synced version links its commit" do
      @parent.create_git_source!(source: "github", source_url: "https://github.com/acme/skills.git", default_branch: "main")
      sha = "a1b2c3d4" * 5
      SkillManager.update!(skill_id: @folder.id, body: "v3", user: @user, from_git_sync: true)
      SkillVersioner.record!(@folder, source: "git", git_head_commit_sha: sha)
      @skill = Skill.new(@folder.reload)

      render_history(editable: true)

      assert_no_selector "button", text: "Roll back to here", visible: :all
      assert_selector "a[href='https://github.com/acme/skills/commit/#{sha}']", text: sha[0, 7]
      assert_text "Synced via"
    end

    test "a version nobody signed reads as the system's" do
      @folder.current_skill_version.update_columns(user_id: nil)
      render_history

      assert_text "System", count: 1
    end

    test "with no versions it says when the first will be recorded" do
      @folder.skill_versions.delete_all
      render_history

      assert_text "No versions yet."
    end
  end
end
