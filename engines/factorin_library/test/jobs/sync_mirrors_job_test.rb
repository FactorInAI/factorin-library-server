# frozen_string_literal: true

require "test_helper"

class SyncMirrorsJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @library = create_library!(name: "Mirrors", owner: create_user!("owner"))
  end

  def create_mirror(library:, source: "github", auto_sync: false, kind: nil)
    folder = create_folder!(library: library, kind: kind, name: "mirror-#{SecureRandom.hex(3)}")
    attrs = {source: source, default_branch: "main", auto_sync: auto_sync}
    attrs[:source_url] = "https://github.com/anthropics/#{SecureRandom.hex(3)}" if source == "github"
    folder.create_git_source!(attrs)
    folder
  end

  test "enqueues a SyncFolderJob for a mirror only when it asked to be kept in sync" do
    kept = create_mirror(library: @library, auto_sync: true)
    create_mirror(library: @library, auto_sync: false)

    assert_enqueued_jobs 1, only: SyncFolderJob do
      SyncMirrorsJob.new.perform
    end
    assert_enqueued_with(job: SyncFolderJob, args: [kept.id])
  end

  test "does not enqueue local-sourced folders" do
    create_mirror(library: @library, source: "local", auto_sync: true)

    assert_no_enqueued_jobs(only: SyncFolderJob) do
      SyncMirrorsJob.new.perform
    end
  end

  test "mirror_ids are the mirrors kept in sync, which mirrors:sync walks" do
    kept = create_mirror(library: @library, auto_sync: true)
    create_mirror(library: @library, auto_sync: false)
    create_mirror(library: @library, source: "local", auto_sync: true)

    assert_includes SyncMirrorsJob.mirror_ids, kept.id
    assert_equal [kept.id], SyncMirrorsJob.mirror_ids & @library.folders.pluck(:id)
  end
end
