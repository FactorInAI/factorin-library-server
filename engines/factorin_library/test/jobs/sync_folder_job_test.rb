# frozen_string_literal: true

require "test_helper"

class SyncFolderJobTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Mirrors", owner: create_user!("owner"))
    @folder = create_folder!(library: @library, name: "mirror")
    @folder.create_git_source!(source: "github", source_url: "https://github.com/org/mirror", default_branch: "main")
  end

  test "syncs the mirror, passing force through" do
    calls = []
    FolderGitSyncer.stub(:sync!, ->(folder, force: false) {
      calls << [folder.id, force]
      folder
    }) do
      SyncFolderJob.perform_now(@folder.id, force: true)
    end
    assert_equal [[@folder.id, true]], calls
  end

  test "skips a mirror that is already syncing" do
    @folder.git_source.update!(is_syncing: true)
    called = false
    FolderGitSyncer.stub(:sync!, ->(*) { called = true }) do
      SyncFolderJob.perform_now(@folder.id)
    end
    assert_not called
  end

  test "a folder that is not a mirror is discarded rather than retried" do
    plain = create_folder!(library: @library, name: "plain")
    assert_nothing_raised { SyncFolderJob.perform_now(plain.id) }
  end

  test "a missing folder is discarded" do
    assert_nothing_raised { SyncFolderJob.perform_now(SecureRandom.uuid) }
  end

  # What `bin/rails mirrors:sync` calls, for a host with no job runner: the
  # same work, with no queue's retry or discard around it.
  test "perform called directly syncs the mirror" do
    calls = []
    FolderGitSyncer.stub(:sync!, ->(folder, force: false) { calls << folder.id }) do
      SyncFolderJob.new.perform(@folder.id)
    end
    assert_equal [@folder.id], calls
  end
end
