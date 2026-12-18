# frozen_string_literal: true

require "test_helper"

# Local writes reach the skill ledger through this job, enqueued from the
# ContentVersion and ContentItem hooks so no writer has to know what a skill is.
# Once recorded, the version is announced through LibraryChanges; what a host
# does with that is its own.
class RecordSkillVersionJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Skills", owner: @user)
  end

  # The executable statement of where a new skill's first version comes from.
  # SkillManager#create! deliberately records none of its own; if this test ever
  # goes green after that changes, there are two writers for one value.
  test "creating a skill enqueues a version for it" do
    assert_enqueued_with(job: RecordSkillVersionJob) do
      SkillManager.create!(library: @library, name: "Hooked", description: "d", user: @user)
    end
  end

  test "perform records a version with the source and user it was given" do
    skill = SkillManager.create!(library: @library, name: "Perform", description: "d", user: @user)

    RecordSkillVersionJob.perform_now(skill.folder.id, source: "api", user_id: @user.id)

    version = skill.folder.current_skill_version
    assert_equal 1, version.version_number
    assert_equal "api", version.source
    assert_equal @user, version.user
  end

  test "perform announces the recorded version" do
    skill = SkillManager.create!(library: @library, name: "Announced", description: "d", user: @user)

    events = library_changes do
      RecordSkillVersionJob.perform_now(skill.folder.id, source: "editor", user_id: @user.id)
    end

    recorded = events.select { it[0] == "library.skill_recorded" }
    assert_equal 1, recorded.size
    assert_equal skill.folder, recorded.first[1][:folder]
    assert_equal skill.folder.current_skill_version, recorded.first[1][:version]
  end

  test "a file saved inside a skill folder enqueues a version for the skill" do
    skill = SkillManager.create!(library: @library, name: "Support", description: "d", user: @user)
    clear_enqueued_jobs

    assert_enqueued_with(job: RecordSkillVersionJob, args: [skill.folder.id, {source: "editor", user_id: @user.id}]) do
      NoteManager.create!(library: @library, folder: skill.folder, name: "ref.md", body: "x", user: @user, source: "editor")
    end
  end

  test "a git-sourced version does not enqueue: the mirror sync records its own" do
    skill = SkillManager.create!(library: @library, name: "Mirrored", description: "d", user: @user)
    clear_enqueued_jobs

    assert_no_enqueued_jobs(only: RecordSkillVersionJob) do
      NoteManager.create!(library: @library, folder: skill.folder, name: "ref.md", body: "x", user: @user, source: "git", from_git_sync: true)
    end
  end

  test "perform skips a skill under a mirror" do
    skill = SkillManager.create!(library: @library, name: "Under", description: "d", user: @user)
    skill.folder.create_git_source!(source: "github", source_url: "https://github.com/org/under", default_branch: "main")

    events = library_changes do
      RecordSkillVersionJob.perform_now(skill.folder.id, source: "editor")
    end

    assert_equal 0, skill.folder.skill_versions.count
    assert_empty events.select { it[0] == "library.skill_recorded" }
  end

  test "perform does nothing for a plain folder" do
    folder = create_folder!(library: @library, name: "Tasks")

    events = library_changes do
      RecordSkillVersionJob.perform_now(folder.id, source: "editor")
    end

    assert_equal 0, SkillVersion.where(folder: folder).count
    assert_empty events.select { it[0] == "library.skill_recorded" }
  end

  private

  def library_changes(&block)
    events = []
    callback = ->(name, _started, _finished, _id, payload) { events << [name, payload] }
    ActiveSupport::Notifications.subscribed(callback, /\Alibrary\./, &block)
    events
  end
end
