# frozen_string_literal: true

# A skill is a Folder with kind "skill": the folder's SKILL.md child carries
# the manifest, and the rest of the subtree holds support files as ordinary
# content items. This owns the skill itself — creating the two-row shape
# (folder + SKILL.md), editing the manifest and the name, moving and archiving
# the folder — so callers never assemble it by hand. The files inside a skill
# are SkillFileManager's; the manifest's text is SkillMd's; the kebab-case
# name rule is Folder's.
#
# Unlike NoteManager/PromptManager this does not include
# ContentItemManager::Base: skills are not a content item kind.
class SkillManager
  SKILL_MD = SkillMd::FILENAME

  class << self
    # Create a new skill: a kind-"skill" folder plus its SKILL.md child.
    # `name` is kebab-normalized. `folder:` nests the skill under an existing
    # folder (nil = root).
    #
    # `license` lands on the folder row, not in the manifest — see #update!.
    #
    # Nothing here records the skill's first version, and nothing should: writing
    # SKILL.md creates a ContentVersion, whose `after_commit on: :create` enqueues
    # RecordSkillVersionJob for the enclosing skill (ContentVersion
    # #enqueue_skill_version). That hook skips source "git" because a mirror sync
    # records its own versions synchronously. A record! call added
    # alongside it is a second writer for a value that already has one — it is
    # idempotent, so it looks harmless, and it quietly makes the job a no-op and
    # every test that counts versions off by one.
    def create!(library:, name:, description:, user: nil, body: nil,
      license: nil, folder: nil, extra_frontmatter: {}, source: "editor",
      attribution: nil, message: nil, from_git_sync: false)
      raise ArgumentError, "Name is required" if name.blank?
      raise ArgumentError, "Description is required" if description.blank?
      validate_lengths!(name, description)
      normalized = normalized_name!(name)
      RoleGuard.authorize!(library, :create, actor: user, record: folder) unless from_git_sync

      result = MirrorReadOnly.write(into: folder, user: user, source: source, attribution: attribution, message: message,
        from_git_sync: from_git_sync) do
        MirrorReadOnly.assert_accepts!(folder, from_git_sync: from_git_sync)
        create_in_transaction!(library, folder, normalized, description, body, license, extra_frontmatter,
          user: user, source: source, attribution: attribution, message: message)
      end
      LibraryChanges.tree_changed(library: library)
      result
    end

    # Move the skill folder under another folder (nil = the library root).
    #
    # source:, attribution:, message: who the move is by, for a mirror's
    # writer (MirrorReadOnly.write).
    def move_to_folder!(skill_id:, folder:, user: nil, from_git_sync: false, source: nil, attribution: nil, message: nil)
      MirrorReadOnly.write(of: Folder.active.skills.find(skill_id), into: folder, user: user, source: source,
        attribution: attribution, message: message, from_git_sync: from_git_sync) do
        move_in_transaction!(skill_id, folder, user: user, from_git_sync: from_git_sync, source: source, attribution: attribution)
      end
    end

    private

    def create_in_transaction!(library, folder, normalized, description, body, license, extra_frontmatter,
      user:, source:, attribution:, message:)
      Folder.transaction do
        skill_folder = Folder.create!(
          library: library,
          parent: folder,
          kind: "skill",
          name: normalized,
          license: normalize_license(license)
        )

        skill_md = SkillMd.build(
          name: normalized,
          description: description,
          body: body.presence || "",
          extra_frontmatter: extra_frontmatter
        )
        write_skill_md!(skill_folder, skill_md, user: user, source: source, attribution: attribution,
          message: message)

        SkillIndexer.apply!(skill_folder)
        Skill.facade_from(skill_folder)
      end
    end

    public

    # Update a skill's manifest and/or name. `skill_id` is the folder id.
    #
    # skip_version: true folds the SKILL.md change into its current version in
    # place rather than appending a new one. It also bypasses the git-source
    # local-edit lock — these are authoritative system/admin metadata edits
    # (e.g. license changes from the admin console), not user content edits
    # that a later git sync would clobber.
    # `license` is the folder's, not the manifest's.
    #
    # A license covers everything beneath it — that is what a repo's LICENSE
    # means — so it belongs on the folder row, where Folder#effective_license
    # already carries it down to every note, prompt and attachment inside. The
    # manifest keeps a `license:` only when a sync brought one from upstream,
    # and Skill#license still prefers it, so a mirrored skill keeps saying what
    # its publisher said.
    #
    # base_version: the version of SKILL.md the writer read, when it says
    # (VersionGuard): a write over a newer one is refused, and nothing is
    # written. base_item_id: the SKILL.md the writer read, when it says: one
    # that has replaced it since is refused the same way.
    #
    # restate_name: write the manifest's `name` again when it has come apart
    # from the folder's (#restate_name!), decided on the manifest as it is
    # under the hold.
    def update!(skill_id:, user: nil, from_git_sync: false, name: nil,
      description: nil, body: nil, license: nil,
      extra_frontmatter: nil, source: "editor", skip_version: false, base_version: nil, base_item_id: nil,
      restate_name: false)
      validate_lengths!(name, description)

      folder = nil
      result = Folder.transaction do
        folder = Folder.active.skills.find(skill_id)
        # A rename takes its turn among the library's moves before it holds
        # the manifest (LinkRewriter.serialize!), and is then asked of the
        # skill as the move it waited for left it: the row read before the
        # wait may name a parent it has since left.
        if name.present? && normalized_name!(name) != folder.name
          LinkRewriter.serialize!(folder.library_id)
          folder = Folder.uncached { Folder.active.skills.find(skill_id) }
        end
        RoleGuard.authorize!(folder.library, :edit, actor: user, record: folder) unless from_git_sync
        manifest = held_manifest(folder, base_version, base_item_id)
        # Deliberately NOT MirrorReadOnly.assert_writable! here, unlike every
        # other method in this class. The mirror owns the manifest and the
        # files; it does not own the library's own fields on the skill. The
        # license is the folder row's, and survives a sync
        # untouched. The lock below is the one that belongs here: it refuses
        # the manifest — description and body — which is what upstream would
        # overwrite.
        write_license!(folder, license, from_git_sync: from_git_sync) unless license.nil?

        # Read past the query cache: what is carried over into the manifest
        # written below (its body, its description, the rest of its
        # frontmatter) is what is there under the hold, not what an earlier
        # read in this request found.
        skill = Folder.uncached { Skill.facade_from(folder).tap(&:frontmatter) }
        restated = restate_name && !skill.manifest_error && skill.frontmatter["name"] != folder.name

        # #contents_mirrored?, not #local_edits_forbidden?. The manifest is a
        # FILE in the skill, so it belongs to the repository wherever the skill
        # sits — the mirror's own root included, where the row itself is the
        # person's (Folder#local_edits_forbidden?) and its name and license are
        # theirs to change. Asking the row's question here would make a
        # skill-that-is-the-mirror wholly untouchable.
        if folder.contents_mirrored? && !from_git_sync && !skip_version
          if !description.nil? || !body.nil?
            raise ArgumentError, "This skill is git-sourced and cannot be edited locally"
          end
        end

        write_manifest = lambda do |renamed|
          next unless renamed || restated || !description.nil? || !body.nil? || !extra_frontmatter.nil?

          skill_md = SkillMd.build(
            name: folder.name,
            # nil means "leave it"; "" means "clear it". With .presence here a
            # description could be written but never removed.
            description: description.nil? ? skill.description : description,
            body: body.nil? ? skill.body : body,
            # Whatever a sync put there, untouched. Nothing local writes it.
            license: skill.frontmatter["license"],
            extra_frontmatter: extra_frontmatter.nil? ? skill.frontmatter : extra_frontmatter
          )
          write_skill_md!(folder, skill_md, item: manifest, user: user, source: source, skip_version: skip_version)
        end

        normalized = normalized_name!(name) if name.present?
        if normalized && normalized != folder.name
          # A skill inside a mirror is the repository's folder, and its
          # name the repository's: renaming it here would write the folder
          # and its manifest with nothing told to the repository. A skill
          # that is the mirror's own root is the person's row, and passes.
          MirrorReadOnly.assert_writable!(folder, from_git_sync: from_git_sync)
          # A path to the renamed skill is rewritten to its new name, and
          # so is a link to it or to a file in it. The manifest is written
          # inside, so a link in it is rewritten in the body that is kept.
          LinkRewriter.around(folder, user: user, source: source) do
            RequirementPathRewriter.around(folder, user: user) { folder.update!(name: normalized) }
            write_manifest.call(true)
          end
        else
          write_manifest.call(false)
        end

        SkillIndexer.apply!(folder)
        Skill.facade_from(folder)
      end
      LibraryChanges.tree_changed(library: folder.library)
      result
    end

    # Writes the manifest's `name` to the folder's, where the two have come
    # apart by something other than #update!: a folder's restore brings a
    # skill back under another name when its own has been taken, and writes
    # a manifest back to a version from before a rename (FolderRestorer).
    # The manifest is otherwise as it was. Nothing is written when it already
    # agrees, or cannot be read: an unreadable one is the person's to repair.
    # Whether it agrees is asked in #update!, of the manifest it holds, and
    # the rest of the frontmatter is carried over from that one: a change to
    # it that landed before the hold is kept.
    def restate_name!(skill_id:, user: nil)
      update!(skill_id: skill_id, user: user, restate_name: true)
    end

    private

    def move_in_transaction!(skill_id, folder, user:, from_git_sync:, source: nil, attribution: nil)
      skill_folder = nil
      result = Folder.transaction do
        skill_folder = Folder.active.skills.find(skill_id)
        if skill_folder.parent_id != folder&.id
          # A move takes its turn among the library's moves, then is asked of
          # the skill and the destination as the move it waited for left them:
          # the rows read before the wait may name parents they have left.
          LinkRewriter.serialize!(skill_folder.library_id)
          Folder.uncached do
            skill_folder = Folder.active.skills.find(skill_id)
            folder = Folder.active.find(folder.id) if folder
          end
        end
        # Both ends: a mirrored skill does not move, and nothing moves into a
        # mirror from outside one.
        unless from_git_sync
          RoleGuard.authorize!(skill_folder.library, :move, actor: user, record: skill_folder)
          RoleGuard.authorize!(skill_folder.library, :create, actor: user, record: folder) if skill_folder.parent_id != folder&.id
        end
        MirrorReadOnly.assert_writable!(skill_folder, from_git_sync: from_git_sync)
        MirrorReadOnly.assert_accepts!(folder, from_git_sync: from_git_sync)
        if skill_folder.parent_id != folder&.id
          # Every declared path to the skill, and its own, stays true, and
          # so does every link to it or to a file in it.
          LinkRewriter.around(skill_folder, user: user, source: source, attribution: attribution) do
            RequirementPathRewriter.around(skill_folder, user: user) do
              skill_folder.update!(parent: folder)
              SkillIndexer.apply!(skill_folder)
            end
          end
        end
        Skill.facade_from(skill_folder)
      end
      LibraryChanges.tree_changed(library: skill_folder.library)
      result
    end

    public

    def archive!(skill_id:, from_git_sync: false, user: nil, source: "editor")
      folder = nil
      Folder.transaction do
        folder = Folder.active.skills.find(skill_id)
        folder.archive!(from_git_sync: from_git_sync, user: user, source: source)
        SkillIndexer.apply!(folder)
      end
      LibraryChanges.tree_changed(library: folder.library) if folder
    end

    # A hard delete, with no archived row to un-archive afterwards — so the
    # mirror rule matters here more than anywhere, not less.
    def destroy!(skill_id:, user: nil, from_git_sync: false)
      folder = Folder.active.skills.find(skill_id)
      RoleGuard.authorize!(folder.library, :delete, actor: user, record: folder) unless from_git_sync
      MirrorReadOnly.assert_writable!(folder, from_git_sync: from_git_sync)
      folder.destroy!
      LibraryChanges.tree_changed(library: folder.library)
    end

    private

    # How many times a save that named no version looks for the manifest
    # again when the one it found was moved away before it was held.
    MANIFEST_ATTEMPTS = 3

    def validate_lengths!(name, description)
      raise ArgumentError, "Name must be #{SkillMd::NAME_MAX_LENGTH} characters or fewer" if name.to_s.length > SkillMd::NAME_MAX_LENGTH
      raise ArgumentError, "Description must be #{SkillMd::DESCRIPTION_MAX_LENGTH} characters or fewer" if description.to_s.length > SkillMd::DESCRIPTION_MAX_LENGTH
    end

    def normalized_name!(name)
      normalized = SkillMd.normalize_name(name)
      raise ArgumentError, "Name must contain letters or numbers" if normalized.blank?
      normalized
    end

    # The skill's SKILL.md under the hold, nil when it has none: the manifest
    # a write is held to and the one it writes, found once and asked under
    # the hold whether it is still this skill's SKILL.md. One moved away or
    # archived since it was found is not written. Whatever has taken its
    # place is refused to a writer that named what it read, which was not
    # that, and is found again by one that named nothing.
    #
    # It is found past the query cache: the hold is a locking read, which the
    # cache neither serves nor is cleared by, so a cached find would hand
    # back the row that moved away each time it was asked again. And it is
    # found again only so many times: a manifest that keeps changing hands
    # is refused like any other that moved on.
    def held_manifest(folder, base_version, base_item_id, attempts: MANIFEST_ATTEMPTS)
      found = current_manifest(folder)
      return if found.nil?

      VersionGuard.hold!(found, base_version)
      held = VersionGuard.held.find(found.id)
      still = !held.is_archived && held.folder_id == folder.id && held.name == SKILL_MD
      return held if still && (base_item_id.blank? || base_item_id.to_s == held.id.to_s)
      if base_version.blank? && base_item_id.blank? && attempts > 1
        return held_manifest(folder, nil, nil, attempts: attempts - 1)
      end

      current = (current_manifest(folder) unless still) || held
      raise VersionGuard::Stale.new(current, ContentVersion.uncached { current.current_version })
    end

    def current_manifest(folder)
      ContentItem.uncached { folder.content_items.active.find_by(name: SKILL_MD) }
    end

    # Persist SKILL.md as the folder's manifest content item, creating it on
    # first write. skip_version folds the change into the current version
    # (ContentVersion#replace_payload!, an update in place). `item` is the
    # manifest row to write, nil for none yet: #update! passes the row it
    # holds, so the row checked is the row written.
    def write_skill_md!(folder, skill_md, user:, source:, skip_version: false, attribution: nil,
      message: nil, item: folder.content_items.active.find_by(name: SKILL_MD))
      payload = {"body" => skill_md}
      NoteSchemaV1.validate!(payload)

      if item.nil?
        item = ContentItem.create!(library: folder.library, folder: folder, kind: "note", name: SKILL_MD)
        ContentVersion.create!(
          content_item: item, version_number: 1, payload: payload,
          schema_version: NoteSchemaV1::VERSION, source: source, user: user, message: message,
          **ContentVersion.attribution_columns(attribution)
        )
      elsif skip_version && item.current_version
        item.current_version.replace_payload!(payload)
      else
        ContentVersion.coalesce_or_create!(
          item: item, payload: payload,
          schema_version: NoteSchemaV1::VERSION, source: source, user: user,
          attribution: attribution, message: message
        )
      end
      NoteIndexer.apply!(item)
      item
    end

    # Blank and "None" both mean "no license of its own", the same three-way
    # rule FolderManager and the content services follow.
    def normalize_license(license)
      (license.blank? || license == "None") ? nil : license
    end

    # The license lands on the folder row — except when the manifest already
    # declares one, which only a sync writes (#create! never does). Skill#license
    # and #own_license both prefer frontmatter, so a row set underneath it is
    # written and then invisible: the person picks a license, is told the skill
    # was updated, and the field comes back saying what the repository said.
    # Refusing says so instead. An unchanged value is not a change, because the
    # form seeds from the declared one and every untouched save resubmits it.
    def write_license!(folder, license, from_git_sync:)
      normalized = normalize_license(license)
      declared = Skill.facade_from(folder).frontmatter["license"].presence
      return if declared && normalized == declared

      if declared && !from_git_sync
        raise ArgumentError,
          "This skill's license is set by its repository in #{SkillMd::FILENAME} and cannot be changed here."
      end

      folder.update!(license: normalized)
    end
  end
end
