# frozen_string_literal: true

# The nightly pull. Fans out one SyncFolderJob per mirror whose owner ticked
# "Sync nightly". One clone per repository however many skills it holds, and
# the ls-remote short-circuit in FolderGitSyncer makes most nights zero
# clones.
#
# Each host schedules it itself, on whatever runs its jobs on a schedule. A
# host with no such runner runs `bin/rails mirrors:sync` from cron or a timer
# instead, which syncs the same mirrors in its own process
# (lib/tasks/mirrors.rake).
class SyncMirrorsJob < ApplicationJob
  queue_as :default

  # The mirrors that keep themselves in sync.
  def self.mirror_ids = Folder.active.auto_synced_mirrors.pluck(:id)

  def perform
    ids = self.class.mirror_ids

    ids.each { |id| SyncFolderJob.perform_later(id) }
    Rails.logger.info("SyncMirrorsJob: enqueued #{ids.size} mirror sync(s)")
  end
end
