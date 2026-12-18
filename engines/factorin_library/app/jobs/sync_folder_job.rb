# frozen_string_literal: true

# Syncs one mirror — a folder with a GitHub source — to the commit its ref
# names. Used for a person's "Sync now" and fanned out from
# SyncMirrorsJob for the mirrors that keep themselves in sync; `bin/rails
# mirrors:sync` calls #perform directly, for a host with no job runner.
class SyncFolderJob < ApplicationJob
  queue_as :default

  retry_on FolderGitSyncer::GitSyncError, wait: :polynomially_longer, attempts: 3

  discard_on ActiveRecord::RecordNotFound
  discard_on ArgumentError # not a mirror

  def perform(folder_id, force: false)
    folder = Folder.active.find(folder_id)

    if folder.is_syncing?
      Rails.logger.info("SyncFolderJob: #{folder_id} is already syncing, skipping")
      return
    end

    FolderGitSyncer.sync!(folder, force: force)
  end
end
