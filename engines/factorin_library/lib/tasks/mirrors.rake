# frozen_string_literal: true

namespace :mirrors do
  # Syncs every mirror that keeps itself in sync (SyncMirrorsJob.mirror_ids),
  # one at a time in this process, for a host with no job runner to schedule
  # SyncMirrorsJob on: run it from cron or a timer. Each sync is the job's own
  # work, called directly, and whatever a sync enqueues in turn runs inline, so
  # all of it is done before the task reports and nothing is left behind when
  # the process exits. A mirror that fails is reported, the rest still sync,
  # and the next run tries it again.
  #
  # A version's diff is the one piece of that work a sync does not get back to
  # on its own: the sync saves the mirror's head with its versions, so a diff
  # that failed after they committed would be skipped by every later run while
  # the head stays put. So a diff raising inside a sync is only reported, and
  # after each sync every version under the mirror still without a diff is
  # diffed again, whether or not the sync had anything to do. A diff that
  # fails there fails the mirror, and the next run replays it. A version whose
  # diff is legitimately empty is rare (a sync writes a version only when the
  # file changed) and costs one recomputation per run.
  desc "Sync every mirror that keeps itself in sync, in this process"
  task sync: :environment do
    ActiveJob::Base.queue_adapter = :inline
    ComputeContentVersionDiffJob.rescue_from(StandardError) do |error|
      warn "mirrors:sync: diff of version #{arguments.first}: #{error.class}: #{error.message} (replayed below)"
    end

    replay_missing_diffs = lambda do |folder_id|
      folder = Folder.find(folder_id)
      folder_ids = [folder.id] + Folder.where(library_id: folder.library_id).under_path(folder.path).pluck(:id)
      ContentVersion.joins(:content_item)
        .where(content_items: {folder_id: folder_ids}, diff: nil)
        .order(:content_item_id, :version_number)
        .pluck(:id)
        .each { |version_id| ComputeContentVersionDiffJob.new.perform(version_id) }
    end

    ids = SyncMirrorsJob.mirror_ids
    failed = ids.count do |id|
      SyncFolderJob.new.perform(id)
      replay_missing_diffs.call(id)
      false
    rescue => error
      warn "mirrors:sync: #{id}: #{error.class}: #{error.message}"
      true
    end
    puts "mirrors:sync: #{ids.size - failed} of #{ids.size} mirror(s) synced"
    exit 1 if failed.positive?
  end

  # Reads every mirror's history once, at the commit it already reflects, so
  # a file its rows hold takes the dates the repository knows for it
  # (written_at). A mirror's first sync reads them by itself; this is for the
  # mirrors synced before written_at was kept, or for one whose dates are
  # wanted again. It moves no mirror to a newer commit, kept in sync or not,
  # writes no file, and is safe to run more than once. A mirror never synced
  # has nothing to date and is left out.
  desc "Date the files every mirror holds from its history, at the commit it reflects"
  task dates: :environment do
    ids = Folder.active.mirrors.where.not(git_sources: {head_commit_sha: nil}).pluck(:id)
    failed = ids.count do |id|
      FolderGitSyncer.sync!(Folder.find(id), force: true, history: true)
      false
    rescue => error
      warn "mirrors:dates: #{id}: #{error.class}: #{error.message}"
      true
    end
    puts "mirrors:dates: #{ids.size - failed} of #{ids.size} mirror(s) dated"
    exit 1 if failed.positive?
  end
end
