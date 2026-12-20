# frozen_string_literal: true

# The one place a whole-skill version is written or read back.
#
# A skill version is a manifest over the skill's subtree — every file pinned to
# a content version by id, number and checksum — plus one checksum over the
# sorted path → file-checksum pairs. It is content-addressed: the same tree
# state has the same checksum whatever produced it, so recording is idempotent
# and a sync of an unchanged commit appends nothing.
#
# Two writers reach record!. The mirror sync calls it synchronously, inside
# its transaction, for every skill under the mirror once the tree is in place.
# Local authoring reaches it through RecordSkillVersionJob, enqueued from the
# item-level write paths, because every surface a host writes through funnels
# into ContentVersion creation and none of them should have to know what a
# skill is.
class SkillVersioner
  class NotASkillError < StandardError; end

  class << self
    # Appends a version for the skill's current subtree, or returns the head
    # unchanged when nothing has changed. `git_head_commit_sha:` names the
    # mirror commit the state came from; when the state is unchanged but the
    # commit is new (upstream touched something outside this skill), the head
    # row is restamped in place rather than duplicated.
    #
    # Two recorders for one skill (a burst of saves enqueues one job each) take
    # turns on the folder's row lock, so the second reads the head the first
    # wrote and either finds the tree unchanged or numbers the next version.
    # The lock is taken on a fresh row so the caller's folder object, which a
    # sync may still be holding changes on, is not reloaded under it.
    def record!(folder, source:, user: nil, git_head_commit_sha: nil)
      raise NotASkillError, "#{folder.path} is not a skill" unless folder.skill?

      Folder.transaction do
        Folder.lock.find(folder.id)

        manifest = build_manifest(folder)
        checksum = checksum_for(manifest)
        head = folder.current_skill_version

        if head && head.checksum == checksum
          head.restamp_commit!(git_head_commit_sha) if git_head_commit_sha.present?
          next head
        end

        folder.skill_versions.create!(
          version_number: (head&.version_number || 0) + 1,
          manifest: manifest,
          checksum: checksum,
          git_head_commit_sha: git_head_commit_sha,
          source: source,
          user: user
        )
      end
    end

    # Whole-skill rollback: write every file back to the state the target
    # version pinned, remove files the target did not have, then record the
    # result. Per-item mechanics are ContentItemRestorer's; a file whose
    # target bytes are already current is left alone, so the new manifest's
    # checksum equals the target's.
    #
    # A file is the row the target pinned, not whatever sits at its path now:
    # one removed from the skill since is archived, and comes back with the
    # directories that held it (#place!); one moved within the skill is
    # written back where it now is, since where a file sits is not versioned;
    # and one moved out of the skill is a refusal.
    #
    # A file the target did not have is archived, as a file a person removes
    # from a skill is, so it and its versions are kept and a rollback forward
    # brings it back. That removal is asked as the archive it is, of each
    # file, beside the `roll_back` asked of the skill: a rollback that only
    # rewrites is an Editor's, and one that removes a file is a Member's.
    #
    # Nothing is held while the rollback is worked out. Each file is written
    # by the write any other change to it would be, lowest id first, which
    # holds that one row and is told the version read here (VersionGuard): a
    # file written to in the meantime is a refusal, and takes the whole
    # rollback with it. A file added to the skill after that reading stays,
    # and the version recorded is the skill as it then stands, so nothing is
    # lost and rolling back again removes it.
    def rollback!(folder, to_version_number:, user: nil)
      raise NotASkillError, "#{folder.path} is not a skill" unless folder.skill?
      RoleGuard.authorize!(folder.library, :roll_back, actor: user, record: folder)
      if folder.contents_mirrored?
        raise ContentItemRestorer::RollbackError,
          "#{folder.name} is synced from a repository; move the mirror's ref instead"
      end

      target = folder.skill_versions.find_by!(version_number: to_version_number)
      wanted = target.content_versions

      Folder.transaction do
        kept = wanted.values.to_set(&:content_item_id)
        leaving = collect_items(folder).values.reject { kept.include?(it.id) }
        # The version each file is at now, by its id: what its write is
        # held to.
        read = ContentVersion.where(content_item_id: kept.to_a + leaving.map(&:id))
          .group(:content_item_id).maximum(:version_number)

        # Files the target version did not know about, first: a name one of
        # them took from a file that comes back is free again. A file whose
        # item was destroyed since is simply not restored: its bytes are
        # still in its versions, but the item that owned them is gone.
        leaving.sort_by(&:id).each { remove!(folder, it, user, base_version: read[it.id]) }

        wanted.values.sort_by(&:content_item_id).each do |version|
          item = place!(folder, version.content_item, user)
          next if item.current_version&.checksum == version.checksum

          ContentItemRestorer.call(content_item: item, target_version_number: version.version_number,
            base_version: read[item.id], user: user)
        end

        recorded = record!(folder, source: "rollback", user: user)
        SkillIndexer.apply!(folder)
        recorded
      end
    rescue ActiveRecord::RecordInvalid => e
      # A name a file or directory needs to come back under is held by
      # something the rollback keeps. Nothing was written.
      raise ContentItemRestorer::RollbackError, "#{folder.name} could not be rolled back: #{e.record.errors.full_messages.to_sentence}"
    rescue VersionGuard::Stale, ActiveRecord::Deadlocked
      # One of its files was written to while the rollback was under way.
      # The transaction has gone, with everything the rollback had done.
      raise ContentItemRestorer::RollbackError, "#{folder.name} changed while it was being rolled back. Nothing was written. Roll back again."
    end

    # {"relative/path" => {"content_item_id", "version_number", "checksum"}}.
    def build_manifest(folder)
      collect_items(folder).sort.to_h do |path, item|
        version = item.current_version
        [path, {
          "content_item_id" => item.id,
          "version_number" => version&.version_number,
          "checksum" => version&.checksum
        }]
      end
    end

    # SHA-256 over the sorted path → checksum pairs, serialized the way
    # ContentVersion.calculate_checksum sorts keys.
    def checksum_for(manifest)
      pairs = manifest.sort.map { |path, entry| [path, entry["checksum"]] }
      Digest::SHA256.hexdigest(pairs.to_json)
    end

    private

    # A file the target did not have leaves the skill: archived with its
    # versions, and with any directory it leaves empty
    # (SkillFileManager.prune_empty_folders!).
    def remove!(skill, item, user, base_version:)
      directory = item.folder
      ContentItem.kind_class(item.kind, :manager_class)
        .archive!(item_id: item.id, user: user, base_version: base_version, source: "rollback", broadcast: false)
      SkillFileManager.prune_empty_folders!(skill, directory)
    end

    # The file the target pinned, in the skill and live. Its own row is
    # held, as the write that follows holds it, so it is read where it is.
    #
    # One still in the skill is returned where it is. One removed since is
    # archived, not gone, and so may be the directories that held it: each
    # comes back too, or, where a live directory has taken its name since,
    # the file comes back in that one, which is the same path. A file whose
    # own name has been taken comes back beside whatever took it.
    #
    # One that is no longer under the skill at all, live or archived, is a
    # refusal, which takes the whole rollback with it: writing to a file that
    # now belongs somewhere else, or recording a tree the target did not
    # describe, would be worse.
    def place!(skill, item, user)
      item = VersionGuard.held.find(item.id)
      directories = []
      node = item.folder
      while node && node.id != skill.id
        directories.unshift(node)
        node = node.parent
      end
      unless node
        reason = if item.is_archived?
          "#{item.name} was moved out of #{skill.name} and removed, so it cannot be brought back here"
        else
          "#{item.name} has been moved out of #{skill.name}. Move it back, then roll back again."
        end
        raise ContentItemRestorer::RollbackError, reason
      end
      return item unless item.is_archived?

      parent = directories.reduce(skill) do |above, directory|
        next directory unless directory.is_archived?

        above.children.active.where("lower(name) = ?", directory.name.downcase).first ||
          directory.tap do
            it.update!(parent: above, is_archived: false)
            LibraryEvent.record!("restored", it, user: user, source: "rollback")
          end
      end
      name = item.name
      if parent.content_items.active.where("lower(name) = ?", name.downcase).exists?
        name = ContentItem.sibling_name(library: item.library, folder_id: parent.id, name: name, label: "restored", hyphenated: true)
      end
      item.update!(folder: parent, name: name, is_archived: false)
      LibraryEvent.record!("restored", item, user: user, source: "rollback")
      item.rebuild_index!
      item
    end

    # Map of subtree-relative path => ContentItem for every item under folder.
    # Ordered so the traversal reads the rows as they stand rather than a
    # cached association: the callers hold the same folder object across the
    # writes they are about to record, and a stale array would manifest a tree
    # that no longer exists.
    def collect_items(folder, prefix = "")
      result = {}
      folder.content_items.active.order(:name).each { |item| result["#{prefix}#{item.name}"] = item }
      folder.children.active.order(:name).each do |child|
        result.merge!(collect_items(child, "#{prefix}#{child.name}/"))
      end
      result
    end
  end
end
