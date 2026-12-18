# frozen_string_literal: true

require "test_helper"
require "rake"

# `bin/rails mirrors:sync` is the whole of a sync on a host with no job
# runner, so what it leaves undone when the process exits stays undone: the
# diffs a sync's versions enqueue run before it reports, a diff that failed
# after its version committed is replayed even when the mirror's head has not
# moved, and one mirror failing fails the run without stopping the rest.
# The sync itself is stubbed: what it writes is a version under the mirror.
class MirrorsSyncTaskTest < ActiveSupport::TestCase
  setup do
    Rails.application.load_tasks unless Rake::Task.task_defined?("mirrors:sync")
    @task = Rake::Task["mirrors:sync"]

    # The task sets the adapter and adds a rescue handler for its own process;
    # put this one's back after each invocation.
    @queue_adapter = ActiveJob::Base.queue_adapter
    @rescue_handlers = ComputeContentVersionDiffJob.rescue_handlers

    @user = create_user!("owner")
    @library = create_library!(name: "Mirrors", owner: @user)
  end

  teardown do
    ActiveJob::Base.queue_adapter = @queue_adapter
    ComputeContentVersionDiffJob.rescue_handlers = @rescue_handlers
  end

  # A mirror holding one note whose versions all have their diffs.
  def create_mirror(name)
    folder = create_folder!(library: @library, name: name)
    item = create_note!(library: @library, folder: folder, name: "README", body: "first", user: @user).item
    folder.create_git_source!(source: "github", source_url: "https://github.com/org/#{name}", default_branch: "main")
    item.content_versions.update_all(diff: "--- settled")
    [folder, item]
  end

  # What a sync writes: a new version of the item, enqueuing its diff.
  def write_version(item, body)
    ContentVersion.create!(
      content_item: item,
      version_number: item.next_version_number,
      schema_version: "1.0",
      source: "git",
      user: @user,
      payload: {"body" => body}
    )
  end

  # Runs the task over `mirrors` with `sync` standing in for the git sync.
  # Answers [stdout, stderr, exit status].
  def run_task(mirrors, sync: ->(folder, force: false) { folder })
    status = 0
    out, err = capture_io do
      SyncMirrorsJob.stub(:mirror_ids, mirrors.map(&:id)) do
        FolderGitSyncer.stub(:sync!, sync) do
          @task.reenable
          @task.invoke
        end
      end
    rescue SystemExit => error
      status = error.status
    end
    [out, err, status]
  end

  test "a version the sync writes is diffed before the sync returns" do
    mirror, item = create_mirror("inline")
    diff_at_return = nil

    out, _err, status = run_task([mirror], sync: ->(folder, force: false) {
      version = write_version(item, "second")
      diff_at_return = version.reload.diff
      folder
    })

    assert_includes diff_at_return, "+second"
    assert_equal 0, status
    assert_includes out, "1 of 1 mirror(s) synced"
  end

  test "a version left without a diff is diffed again when the mirror's head has not moved" do
    mirror, item = create_mirror("unchanged")
    stranded = write_version(item, "second")
    stranded.update_columns(diff: nil)

    _out, _err, status = run_task([mirror])

    assert_includes stranded.reload.diff, "+second"
    assert_equal 0, status
  end

  test "a diff that keeps failing fails its mirror, the rest still sync, and the run exits nonzero" do
    broken, broken_item = create_mirror("broken")
    healthy, healthy_item = create_mirror("healthy")
    builder = ContentVersionDiffBuilder.method(:call)
    failing_builder = ->(previous_version:, current_version:) {
      raise "diff unavailable" if current_version.content_item_id == broken_item.id
      builder.call(previous_version: previous_version, current_version: current_version)
    }
    written = {}

    out, err, status = ContentVersionDiffBuilder.stub(:call, failing_builder) do
      run_task([broken, healthy], sync: ->(folder, force: false) {
        item = (folder.id == broken.id) ? broken_item : healthy_item
        written[folder.id] = write_version(item, "second")
        folder
      })
    end

    assert_equal 1, status
    assert_nil written[broken.id].reload.diff
    assert_includes written[healthy.id].reload.diff, "+second"
    assert_includes err, "(replayed below)"
    assert_includes err, "mirrors:sync: #{broken.id}: RuntimeError: diff unavailable"
    assert_includes out, "1 of 2 mirror(s) synced"
  end
end
