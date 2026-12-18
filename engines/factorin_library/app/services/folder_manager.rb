# frozen_string_literal: true

# CRUD for the place half of the library: real Folder rows a person creates
# (a host that makes a bare folder may create the Folder directly). Every
# mutation announces the tree changed (LibraryChanges), because a folder change
# moves rows a tree draws — there is no single node to replace.
#
# Conversion between an ordinary folder and a skill folder lives here too: a
# skill *is* a folder, so becoming one is a `kind` update plus an index rebuild,
# not a copy into a different table.
class FolderManager
  # A folder becomes a skill only if its subtree already reads as one: the
  # AgentSkills spec requires a SKILL.md manifest and a kebab-case name.
  class NotConvertibleError < StandardError; end

  # A folder may not cross into or out of a skill.
  #
  # A skill is a Folder whose subtree IS the skill — SKILL.md and the support
  # files it refers to. Reparenting one of those subfolders into the ordinary
  # library takes its files with it and leaves a skill still claiming them; the
  # break is silent until something reads a file that is no longer there. The
  # same in reverse puts library content inside a skill, where the tree renders
  # it as a skill file. Move the skill itself, or move files one at a time.
  class SkillBoundaryError < StandardError; end

  class << self
    # `from_git_sync:` is the sync's way through the mirror rule, the same
    # keyword the kind services take. Nothing else passes it.
    #
    # broadcast: false when this is one step of a larger operation that will
    # refresh the tree itself, as on ContentItemManager::Base.create!.
    def create!(library:, name:, parent: nil, user: nil, broadcast: true, from_git_sync: false)
      RoleGuard.authorize!(library, :create, actor: user, record: parent) unless from_git_sync
      MirrorReadOnly.assert_accepts_folder!(parent, from_git_sync: from_git_sync)
      folder = Folder.create!(library: library, parent: parent, name: name.to_s.strip)
      LibraryChanges.tree_changed(library: library) if broadcast
      folder
    end

    # Rename, reparent, and set the two things a folder says about everything
    # inside it — all in one write, so the cached-path rewrite runs once.
    # `parent:` is left out to keep the folder where it is; pass nil to move it
    # to the library root.
    #
    # License follows the same three-way rule content items use: nil means no
    # change, a value sets it, and blank or "None" clears it back to inheriting.
    # There is no way to say "unlicensed, and do not inherit either" — "None"
    # is inherit, not a value of its own — which is a known gap, not a rule.
    #
    # `git_source_attributes:` is the folder's git section, passed through to
    # the nested attributes GitSourced declares: a GitHub source makes the
    # folder a mirror (GitSource#mirrors_do_not_nest says where that is
    # allowed), a local one is dropped, `_destroy` detaches it.
    #
    # `source:`, `attribution:` and `message:` say who the change is by, for
    # a mirror's writer (MirrorReadOnly.write): a rename or a move inside a
    # mirror the host writes back is a change to its repository.
    def update!(folder_id:, name: nil, license: nil, user: nil, from_git_sync: false,
      source: nil, attribution: nil, message: nil, **options)
      folder = Folder.active.find(folder_id)
      attrs = change_to(folder, name: name, license: license, user: user, from_git_sync: from_git_sync, **options)
      MirrorReadOnly.write(of: folder, into: attrs[:parent], user: user, source: source,
        attribution: attribution, message: message, from_git_sync: from_git_sync) do
        Folder.transaction do
          # The folder as it is now, held: a mirror's writer runs this one
          # write at a time, so by the time it runs another may have moved,
          # renamed or archived the folder, or its destination. What changes,
          # and whether this person may change it, is asked again of the row
          # as held, so a path is never written from a parent it has left.
          #
          # The destination is held with it, for as long as the folder: a
          # move of the destination itself waits, so the folder never lands
          # under a mirror the destination entered after it was read. Both
          # rows are taken in one statement, in id order, so two moves
          # crossing each other wait in turn.
          unless from_git_sync
            # A move or a rename takes its turn among the library's before it
            # holds a row (LinkRewriter.serialize!).
            LinkRewriter.serialize!(folder.library_id) if attrs.key?(:name) || attrs.key?(:parent)
            Folder.where(id: [folder.id, options[:parent]&.id].compact).order(:id).lock.load
            folder.reload
            raise ActiveRecord::RecordNotFound, "Couldn't find Folder with 'id'=#{folder.id}" if folder.is_archived?
            options[:parent] = Folder.active.find(options[:parent].id) if options[:parent]
            attrs = change_to(folder, name: name, license: license, user: user, from_git_sync: from_git_sync, **options)
          end
          moving = attrs.key?(:parent)
          # Both ends of a move: a folder cannot be renamed or reconfigured
          # inside a mirror — the mirror's own root can, its row is the
          # person's — and nothing can be moved into one from outside it
          # either, the destination would be overwritten by the next sync.
          MirrorReadOnly.assert_writable!(folder, from_git_sync: from_git_sync)
          MirrorReadOnly.assert_accepts!(attrs[:parent], from_git_sync: from_git_sync) if moving
          next if attrs.empty?

          enforce_skill_boundary!(folder, attrs[:parent]) if moving

          moves = attrs.key?(:name) || moving
          apply = -> {
            folder.update!(attrs)
            SkillIndexer.apply!(folder) if folder.skill?
            RequirementsProjector.reresolve!(folder.library_id) if moves
          }
          # Every declared skill path into or out of the folder stays
          # true, and so does every link to what is under it.
          if moves && !from_git_sync
            LinkRewriter.around(folder, user: user, source: source, attribution: attribution) do
              RequirementPathRewriter.around(folder, user: user, &apply)
            end
          else
            apply.call
          end
        end
      end
      LibraryChanges.tree_changed(library: folder.library) if attrs.any?
      folder
    end

    def move_to_folder!(folder_id:, folder:, user: nil, from_git_sync: false, **written_by)
      update!(folder_id: folder_id, parent: folder, user: user, from_git_sync: from_git_sync, **written_by)
    end

    private

    # What an update changes about `folder` as it is read here, as the
    # attributes to write, after asking whether `user` may make that change.
    def change_to(folder, name:, license:, user:, from_git_sync:, **options)
      # A form that always posts the folder's place moves it only when the
      # place changed: saving a new name where it already is, is a rename.
      moving = options.key?(:parent) && options[:parent]&.id != folder.parent_id
      renaming = name.present? && name.to_s.strip != folder.name
      unless from_git_sync
        # A move, a rename or neither (the license, the git section). The first
        # two change the folder itself, so RoleGuard asks them of the folder
        # holding it (ContentAccess::ON_ITSELF).
        action = if moving then :move
        elsif renaming then :rename
        else :edit
        end
        RoleGuard.authorize!(folder.library, action, actor: user, record: folder)
        # The other end of a move: the folder it lands in, the library root for nil.
        RoleGuard.authorize!(folder.library, :create, actor: user, record: options[:parent]) if moving
      end
      attrs = {}
      attrs[:name] = name.to_s.strip if renaming
      attrs[:parent] = options[:parent] if moving
      attrs[:license] = normalize_license(license) unless license.nil?
      attrs[:git_source_attributes] = options[:git_source_attributes] if options[:git_source_attributes].present?
      attrs
    end

    def normalize_license(license)
      (license.blank? || license == "None") ? nil : license
    end

    # The skill a folder belongs to must be the same before and after the move.
    # A skill itself is exempt: moving a skill moves the whole thing, which is
    # the one rearrangement that keeps it intact.
    # A conversion moves every file under the folder across the seam between
    # a skill's files and the library's (ContentIndexerBase.skip?): becoming a
    # skill takes their kind-index rows away, becoming a folder gives them
    # back. Each kind's indexer already knows which, so the subtree is simply
    # re-indexed.
    def reindex_subtree_files!(folder)
      folder_ids = [folder.id] + Folder.where(library_id: folder.library_id).under_path(folder.path).pluck(:id)
      ContentItem.active.where(folder_id: folder_ids).includes(:folder).find_each do |item|
        ContentItem.kind_class(item.kind, :indexer_class).apply!(item)
      end
    end

    def enforce_skill_boundary!(folder, new_parent)
      return if folder.skill?

      was = folder.enclosing_skill
      becomes = new_parent&.skill? ? new_parent : new_parent&.enclosing_skill
      return if was == becomes

      raise SkillBoundaryError,
        "#{folder.path} would move #{was ? "out of skill #{was.name}" : "into skill #{becomes.name}"}; " \
        "move the skill itself, or move files individually"
    end

    public

    # Archiving a folder hides its whole subtree: the tree builder reaches a
    # child through its parent, so a live child of an archived folder has no
    # reachable node. The rows stay put, each with the moment it was archived,
    # and come back when a folder above them is put back to a time before it
    # (FolderRestorer). Refused inside a mirror (Folder#archive! says why).
    def archive!(folder_id:, from_git_sync: false, user: nil, **written_by)
      folder = Folder.find(folder_id)
      folder.archive!(from_git_sync: from_git_sync, user: user, **written_by)
      LibraryChanges.tree_changed(library: folder.library)
      folder
    end

    # ── Conversion ───────────────────────────────────────────────────────────

    # Folder → skill. Still refuses without a manifest, so no skill is ever
    # without its SKILL.md.
    #
    # The AgentSkills spec wants a lowercase hyphenated folder, so the name is
    # applied rather than enforced: "My Cool Skill" becomes "my-cool-skill" and
    # keeps "My Cool Skill" as its label in SKILL.md frontmatter.
    def convert_to_skill!(folder_id:, user: nil, from_git_sync: false)
      folder = Folder.active.find(folder_id)
      converted = Folder.transaction do
        unless from_git_sync
          # A conversion may rename the folder, so it takes its turn among the
          # library's moves (LinkRewriter.serialize!) and is then asked of the
          # folder as the move it waited for left it: the row read before the
          # wait may name a parent it has since left, under another grant.
          LinkRewriter.serialize!(folder.library_id)
          folder = Folder.uncached { Folder.active.find(folder_id) }
          RoleGuard.authorize!(folder.library, :convert, actor: user, record: folder)
        end
        next false if folder.skill?

        # SkillDiscovery converts during every sync, which is the one caller that
        # may: what a mirror's folders are is the repository's to say.
        MirrorReadOnly.assert_writable!(folder, from_git_sync: from_git_sync)
        assert_convertible_to_skill!(folder)

        title = folder.name
        kebab = SkillMd.normalize_name(title)
        raise NotConvertibleError, "\"#{title}\" leaves nothing usable as a skill name." if kebab.blank?

        # A new name is a rename like any other, made while the folder is
        # still a plain one, so every link into it is rewritten to the same
        # rows it pointed at (LinkRewriter); the kind changes after, and
        # LinkProjector.kind_changed! moves the links to SKILL.md onto the
        # skill. Under a sync, which writes no one's files, links are
        # projected again from the tree as it is.
        if kebab != title && from_git_sync
          items, folders = subtree_ids(folder)
          folder.update!(name: kebab)
          LinkProjector.reresolve!(folder.library_id, item_ids: items, folder_ids: folders, names: [title, kebab])
        elsif kebab != title
          LinkRewriter.around(folder, user: user) { folder.update!(name: kebab) }
        end
        folder.update!(kind: "skill")
        rename_in_manifest!(folder) if kebab != title
        SkillIndexer.apply!(folder)
        reindex_subtree_files!(folder)
        LinkProjector.kind_changed!(folder)
        true
      end
      LibraryChanges.tree_changed(library: folder.library) if converted
      folder
    end

    # Skill → folder. Always allowed: the files stay exactly where they are and
    # SKILL.md becomes an ordinary note again. What does not survive is the
    # skill's identity as a skill — its index row and the requirement rows that
    # pointed at it as a skill — since nothing can require a folder.
    def convert_to_folder!(folder_id:, user: nil, from_git_sync: false)
      folder = Folder.active.find(folder_id)
      RoleGuard.authorize!(folder.library, :convert, actor: user, record: folder) unless from_git_sync
      return folder unless folder.skill?

      MirrorReadOnly.assert_writable!(folder, from_git_sync: from_git_sync)

      Folder.transaction do
        folder.update!(kind: nil)
        folder.skill_index&.destroy!
        SubtreeArchiver.drop_requirements!(folder_ids: [folder.id])
        reindex_subtree_files!(folder)
        LinkProjector.kind_changed!(folder)
      end
      LibraryChanges.tree_changed(library: folder.library)
      folder
    end

    # Whether a folder could become a skill — the same test the conversion
    # enforces, asked without raising.
    def convertible_to_skill?(folder)
      convert_to_skill_error(folder).nil?
    end

    # Why not, in the words the folder's page shows. Public because refusing
    # without saying why is what makes a disabled button infuriating.
    def convert_to_skill_error(folder)
      if !holds_skill_md?(folder)
        "A skill needs a #{SkillMd::FILENAME} file at its root."
      elsif nested_in_skill?(folder)
        "A skill cannot live inside another skill."
      end
    end

    private

    # Keeping the manifest's `name` in step with the folder it describes.
    # The folder was kebab-cased on its way to being a skill, so the manifest's
    # `name` has to follow it — that key is the skill's identity and every
    # installer keys on it matching the folder.
    #
    # The name the person typed is not kept anywhere: a skill has one name,
    # and this is it.
    def rename_in_manifest!(folder)
      manifest = folder.content_items.active.find_by(name: SkillMd::FILENAME)
      return unless manifest

      body = manifest.current_payload["body"].to_s
      updated = SkillMd.canonicalize(body, name: folder.name)
      return if updated == body

      # source "system", user nil: the app wrote this, not a person — the
      # person renamed a folder and this followed from it.
      ContentVersion.coalesce_or_create!(
        item: manifest, payload: manifest.current_payload.merge("body" => updated),
        schema_version: NoteSchemaV1::VERSION, source: "system", user: nil,
        message: "Named #{folder.name} as it became a skill"
      )
    end

    # [item ids, folder ids] of the folder and everything under it.
    def subtree_ids(folder)
      folders = Folder.active.where(library_id: folder.library_id)
        .where("path = ? OR path LIKE ?", folder.path, "#{Folder.sanitize_sql_like(folder.path)}/%").pluck(:id)
      [ContentItem.active.where(folder_id: folders).pluck(:id), folders]
    end

    def assert_convertible_to_skill!(folder)
      message = convert_to_skill_error(folder)
      raise NotConvertibleError, message if message
    end

    def holds_skill_md?(folder)
      folder.content_items.active.exists?(name: SkillMd::FILENAME)
    end

    def nested_in_skill?(folder)
      folder.self_and_ancestors.any? { |ancestor| ancestor != folder && ancestor.skill? }
    end
  end
end
