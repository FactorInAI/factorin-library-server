# frozen_string_literal: true

require "tmpdir"

# Brings a mirror — a folder with a GitHub source — to the commit its ref
# names (GitSource#sync_ref), and finds the skills inside it.
#
#   FolderGitSyncer.sync!(folder)
#
# 1. Resolve the ref. If it is the commit the mirror already reflects, stop:
#    that is the nightly no-op, one network round trip and no clone.
# 2. Clone (GitRemote.clone_ref) and take `source_path` or the repository
#    root. A mirror's first sync, or one asked for its `history:` (which
#    reads the commit it already reflects, not its ref's head), clones the
#    whole history and reads when each file there was written from it
#    (GitRemote.file_dates); any later sync is a depth-1 clone, since a file
#    it creates or rewrites changed since the last synced commit and is
#    written when the head was committed (GitRemote.head_time).
# 3. Materialize the subtree against the folder (ContentTreeMaterializer),
#    each file written or rewritten with its dates.
# 4. Discover skills (SkillDiscovery, shared with the folder upload): a folder
#    whose direct children include SKILL.md, and that is not already inside a
#    skill, becomes one; a skill whose SKILL.md is gone reverts.
# 5. Record the commit on the source and a skill version for every skill under
#    the mirror. The tree checksum makes that a no-op where nothing changed.
#
# 3 to 5 happen in one transaction. A single-skill repository is the case
# where the mirror and the skill are one folder, and it needs nothing special.
class FolderGitSyncer
  class GitSyncError < StandardError; end

  class << self
    def sync!(folder, force: false, history: false)
      raise ArgumentError, "#{folder.name} is not a mirror" unless folder.is_a?(Folder) && folder.mirror?

      git_source = folder.git_source
      git_source.update!(is_syncing: true)

      begin
        token = GitRemote.token_for(git_source)
        synced_from = git_source.head_commit_sha
        # Asked for its history, a mirror already synced is read at the
        # commit it reflects rather than its ref's head: the pass dates the
        # files it holds and moves it nowhere (mirrors:dates).
        reflected = history && synced_from
        ref = reflected || git_source.sync_ref
        head_sha = reflected || GitRemote.resolve_ref(git_source.source_url, ref, token: token)
        if !force && head_sha == git_source.head_commit_sha
          Rails.logger.info("FolderGitSyncer: #{folder.path} already at #{head_sha[0, 7]}")
          return folder
        end

        license = detect_repo_license(git_source, token)

        Dir.mktmpdir("mirror-sync") do |tmpdir|
          clone_path = File.join(tmpdir, "repo")
          history ||= synced_from.nil?
          GitRemote.clone_ref(git_source.source_url, ref, clone_path, token: token, history: history)

          subtree = git_source.subtree_path
          root = subtree ? File.join(clone_path, subtree) : clone_path
          raise GitSyncError, "Path not found in repository: #{subtree}" unless File.directory?(root)

          dates = history ? GitRemote.file_dates(clone_path, subtree) : {}
          head_time = GitRemote.head_time(clone_path) unless history

          result = nil
          Folder.transaction do
            # One at a time with a host's writer (MirrorReadOnly.write), which
            # holds this row while it writes: a mirror it brought to another
            # commit while this sync was cloning is left there, since this
            # clone may be the older of the two, and whatever sync follows
            # reads the ref again.
            git_source.lock!
            if git_source.head_commit_sha != synced_from
              Rails.logger.info("FolderGitSyncer: #{folder.path} moved to #{git_source.short_head_commit_sha} during the sync; left there")
              next
            end

            # Written once, and never again: a license the row already has —
            # detected by an earlier sync or set by an admin — is left alone,
            # so an override survives every sync after it. Following upstream
            # is a stated non-goal, not an oversight. Note too that this runs
            # after the fast-forward return above, so a mirror with no license
            # picks one up on the next forced sync (the Sync button), not the
            # nightly no-op.
            folder.update!(license: license) if license.present? && folder.license.blank?
            result = ContentTreeMaterializer.call(
              folder: folder, directory: root, source: "git", transform: SkillDiscovery.skill_md_canonicalizer(folder),
              dates: dates, written_otherwise: head_time && WrittenAt::Dates.at(head_time)
            )
            record!(folder, head_sha, read_ref: !reflected)
            # One row of the library's activity for the sync, however many
            # files it changed (LibraryActivity).
            LibraryEvent.record!("synced", folder, source: "git") if result.changed?
          end

          result&.errors&.each do |path, message|
            Rails.logger.warn("FolderGitSyncer: #{folder.path}/#{path}: #{message}")
          end
          LibraryChanges.tree_changed(library: folder.library) if result&.changed?
        end
      rescue GitRemote::Error => e
        raise GitSyncError, e.message
      ensure
        # The in-progress flag clears whatever else failed, so a sync that
        # blew up does not leave the button disabled.
        git_source.update_columns(is_syncing: false)
      end

      folder.reload
    end

    # Steps 4 and 5 alone, for a mirror whose tree already is the commit's:
    # a host that wrote the change to the repository itself (MirrorReadOnly)
    # has nothing to clone. Inside the caller's transaction. `read_ref: false`
    # keeps the source's sync time (GitSource#record_sync!).
    def record!(folder, head_sha, read_ref: true)
      skills = SkillDiscovery.discover!(folder)
      folder.git_source.record_sync!(head_sha, read_ref: read_ref)
      record_skill_versions!(skills, head_sha)
      backfill_missing_skill_versions!(folder, head_sha)
    end

    private

    # `skills` is SkillDiscovery.discover!'s own answer, not a second query of
    # our own: discovery renames a folder it converts, so asking again with the
    # object from before would match nothing (see SkillDiscovery.discover!).
    #
    # Then a post-condition, because a sync that misses a skill must not go
    # unnoticed, whatever the cause. Every skill under a synced
    # mirror has a version; one that does not is a sync that quietly did half
    # its job, whatever the reason this time. So the sweep asks the database
    # rather than trusting the list, records what is missing, and says so at
    # error level. SkillVersioner.record! is content-addressed, so a skill that
    # already has its version is a no-op and the sweep costs one query.
    def record_skill_versions!(skills, head_sha)
      skills.find_each do |skill|
        SkillVersioner.record!(skill, source: "git", git_head_commit_sha: head_sha)
      end
    end

    def backfill_missing_skill_versions!(mirror, head_sha)
      SkillDiscovery.skills_under(mirror.reload).where.missing(:skill_versions).find_each do |skill|
        Rails.logger.error(
          "FolderGitSyncer: #{skill.path} had no version after discovery; recording one. " \
          "Something between discovery and the ledger is dropping skills."
        )
        SkillVersioner.record!(skill, source: "git", git_head_commit_sha: head_sha)
      end
    end

    # GitHub's own detected SPDX license for the repository, set on the mirror
    # folder so effective_license carries it to every skill and note beneath.
    # An upstream `license:` in a SKILL.md still wins for that skill. Best
    # effort: nil when GitHub recognizes none or the lookup fails.
    def detect_repo_license(git_source, token)
      slug = git_source.github_slug
      return nil unless slug

      # `slug` comes from a URL a person typed, so what authenticates this matters:
      # the same token the clone uses (GitRemote.token_for), whatever the host
      # answered for this source. Nil reads anonymously.
      GithubRepoFetcher.new(slug, token: token).license_label
    rescue => e
      Rails.logger.info("FolderGitSyncer: license detection failed for #{git_source.source_url}: #{e.message}")
      nil
    end
  end
end
