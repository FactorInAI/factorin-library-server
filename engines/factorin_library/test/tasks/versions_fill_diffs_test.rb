# frozen_string_literal: true

require "test_helper"
require "rake"

# `bin/rails versions:fill_diffs` computes the diff a note or prompt version
# is missing, as the file is served, and leaves a diff already there alone.
class VersionsFillDiffsTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("versions:fill_diffs")
    @task = Rake::Task["versions:fill_diffs"]
    @user = create_user!("owner")
    @library = create_library!(name: "Diffs", owner: @user)
  end

  def run_task(env = {})
    env.each { |key, value| ENV[key] = value }
    capture_io { @task.invoke }.first
  ensure
    env.each_key { ENV.delete(it) }
    @task.reenable
  end

  test "a version that changed only its frontmatter gets the diff it was missing" do
    item = create_note!(library: @library, name: "Plan", body: "Same\n", user: @user).item
    NoteManager.update!(item_id: item.id, user: @user, user_frontmatter: {"status" => "done"})
    ContentVersion.update_all(diff: "--- settled")
    first, second = item.content_versions.order(:version_number).to_a
    second.update_columns(diff: nil)

    assert_match "1 to fill", run_task("DRY_RUN" => "1")
    assert_nil second.reload.diff

    assert_match "1 computed, 0 with nothing to show", run_task
    assert_includes second.reload.diff, "+status: done"
    assert_equal "--- settled", first.reload.diff
  end
end
