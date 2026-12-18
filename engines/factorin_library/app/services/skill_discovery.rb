# frozen_string_literal: true

# Finds the skills in a subtree, whichever way its files arrived.
#
# A folder whose direct children include SKILL.md, and that is not already
# inside a skill, becomes one; a skill whose SKILL.md is gone reverts.
# FolderManager carries the rules, so discovery adds none — a folder named
# "My Notes" converts as readily as one named "my-notes".
#
# The mirror sync and the folder upload both materialize a directory and then
# call this, in that order. It takes a plain Folder and knows nothing about
# where the bytes came from.
module SkillDiscovery
  class << self
    # Every folder in the subtree (the root included), nearest the root first
    # so a skill claims its subfolders before they are considered.
    #
    # Returns the skills under `root` afterwards, and reloads `root` to get
    # them, because converting a folder RENAMES it: becoming a skill requires a
    # kebab-case name, so a mirror the person called "My Tester" is "my-tester"
    # by the time this returns. Both callers want that list, and a caller
    # asking for it straight afterwards, holding the object from before, would
    # find nothing: #skills_under matches on the path, and the stale name
    # matches nothing. A mirror whose name was not already kebab-case would
    # record no skill version at all, and the sync would report success.
    # Handing the list back is what makes that unsayable.
    def discover!(root)
      subtree = [root] + Folder.active.where(library_id: root.library_id)
        .where("path LIKE ?", "#{Folder.sanitize_sql_like(root.path)}/%")
        .order(:path).to_a

      subtree.each do |folder|
        folder.reload
        has_manifest = folder.content_items.active.exists?(name: SkillMd::FILENAME)

        if folder.skill? && !has_manifest
          FolderManager.convert_to_folder!(folder_id: folder.id, from_git_sync: true)
        elsif !folder.skill? && has_manifest && FolderManager.convertible_to_skill?(folder)
          FolderManager.convert_to_skill!(folder_id: folder.id, from_git_sync: true)
        elsif folder.skill?
          SkillIndexer.apply!(folder)
        end
      rescue FolderManager::NotConvertibleError, ActiveRecord::RecordInvalid => e
        # One folder that will not convert does not stop the rest of the tree,
        # but it is not a warning either: the person has a SKILL.md and no
        # skill, and nothing else will tell them. At error level, with the
        # class, so it is greppable and alertable.
        Rails.logger.error(
          "SkillDiscovery: #{folder.path} holds a #{SkillMd::FILENAME} and did not become a skill " \
          "(#{e.class}: #{e.message})"
        )
      end

      skills_under(root.reload)
    end

    # A ContentTreeMaterializer `transform:` that stores SKILL.md in the
    # editor's canonical form, so the first local diff shows real changes. The
    # name is forced to the folder's — the AgentSkills identity — and the folder
    # is the manifest's own parent, which for a discovered skill is the
    # subfolder holding it and for a root-level manifest is `root` itself.
    def skill_md_canonicalizer(root)
      lambda do |path, bytes|
        next bytes unless File.basename(path) == SkillMd::FILENAME

        dirs = path.split("/")[0..-2]
        name = dirs.empty? ? root.name : dirs.last
        SkillMd.canonicalize(bytes.dup.force_encoding("utf-8"), name: SkillMd.normalize_name(name))
      rescue => e
        Rails.logger.warn("SkillDiscovery: SKILL.md canonicalization failed at #{path}: #{e.message}")
        bytes
      end
    end

    # The skills at or under root, for recording a version of each after a
    # write. The tree checksum makes that a no-op where nothing changed.
    def skills_under(root)
      Folder.active.skills.where(library_id: root.library_id)
        .where("path = ? OR path LIKE ?", root.path, "#{Folder.sanitize_sql_like(root.path)}/%")
    end
  end
end
