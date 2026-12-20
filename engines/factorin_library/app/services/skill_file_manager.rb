# frozen_string_literal: true

# The files inside a skill: adding, editing, renaming and removing the support
# files and directories under a kind-"skill" folder. A thin layer over
# NoteManager and AttachmentManager — a support file follows the same rule as
# every other file in the library, markdown is a note and anything else an
# attachment — that additionally keeps the tree the way a skill expects it
# (no empty directories, SKILL.md always at the root) and re-indexes the
# skill after every write. The skill itself, its manifest and its name are
# SkillManager's.
#
# The role is asked of what each write really touches (RoleGuard), as it is
# for any other file: the file edited or removed, the directory removed, and
# for a new file or a move the folder it lands in, which is the deepest
# directory on its path that already exists (a directory made on the way is
# made inside that one). So a grant on one directory of a skill writes there
# and nowhere else in the skill.
class SkillFileManager
  SKILL_MD = SkillMd::FILENAME

  class << self
    # A change to a skill's files, made through MirrorReadOnly.write: under a
    # mirror the host writes back it goes to the repository, and anywhere
    # else the block simply runs.
    def writing(skill_id, user:, source:, from_git_sync:, &block)
      MirrorReadOnly.write(into: Folder.active.skills.find(skill_id), user: user, source: source,
        from_git_sync: from_git_sync, &block)
    end

    # Add a support file to the skill's subtree, creating intermediate child
    # folders as needed.
    def add_file!(skill_id:, directory:, filename:, body:, user: nil, source: "editor", from_git_sync: false)
      validate_filename!(filename)
      validate_directory!(directory)

      folder = nil
      result = writing(skill_id, user: user, source: source, from_git_sync: from_git_sync) do
        Folder.transaction do
          folder = Folder.active.skills.find(skill_id)
          segments = directory.to_s.chomp("/").split("/")
          RoleGuard.authorize!(folder.library, :create, actor: user, record: deepest_subfolder(folder, segments)) unless from_git_sync
          MirrorReadOnly.assert_accepts!(folder, from_git_sync: from_git_sync)
          target = ensure_subfolder!(folder, segments)
          if target.content_items.active.where("lower(name) = ?", filename.downcase).exists?
            raise ArgumentError, "File '#{directory.chomp("/")}/#{filename}' already exists"
          end

          create_support_file!(folder, target, filename, body, user: user, source: source)
          SkillIndexer.apply!(folder)
          Skill.facade_from(folder)
        end
      end
      LibraryChanges.tree_changed(library: folder.library)
      result
    end

    # Update a support file: content and/or rename/move within the subtree.
    #
    # body: nil means there is no new content — the file is only being renamed
    # or moved. That is not the same as an empty body, and the difference is
    # expensive to get wrong: handing the *current* bytes back in as new ones,
    # for a file the caller cannot edit as text, would make every rename
    # download the file, upload it again at a fresh key, and mint a version
    # identical to the one before it.
    #
    # base_version: the version of the file the writer read, when it says
    # (VersionGuard): a write over a newer one is refused, and nothing is
    # written or moved. base_item_id: the file the writer read, when it says:
    # a path is resolved here, and may have come to name another file since.
    def update_file!(skill_id:, original_path:, directory:, filename:, body: nil,
      content_type: nil, user: nil, source: "editor", from_git_sync: false, base_version: nil, base_item_id: nil)
      validate_filename!(filename)
      validate_directory!(directory)

      folder = nil
      result = writing(skill_id, user: user, source: source, from_git_sync: from_git_sync) do
        Folder.transaction do
          folder = Folder.active.skills.find(skill_id)
          source_folder, item = locate_file(folder, original_path)
          segments = directory.to_s.chomp("/").split("/")
          unless from_git_sync
            RoleGuard.authorize!(folder.library, :edit, actor: user, record: item || folder)
            # Both ends of a move: the file leaves a directory its mover may
            # change, and lands in one they may create in.
            destination = deepest_subfolder(folder, segments)
            if item && destination.id != source_folder.id
              RoleGuard.authorize!(folder.library, :move, actor: user, record: item)
              RoleGuard.authorize!(folder.library, :create, actor: user, record: destination)
            end
          end
          MirrorReadOnly.assert_accepts!(folder, from_git_sync: from_git_sync)
          raise ArgumentError, "Original file not found: #{original_path}" unless item

          # A move or a rename takes its turn among the library's before it
          # holds the file (LinkRewriter.serialize!).
          relative = source_folder.path.delete_prefix(folder.path).delete_prefix("/").split("/")
          LinkRewriter.serialize!(folder.library_id) if !from_git_sync && (filename != item.name || segments != relative)
          # The file as the write holds it: one moved or removed since it was
          # found above is not the file at this path any more.
          held = VersionGuard.held.find(item.id)
          if held.is_archived? || held.folder_id != source_folder.id
            raise ArgumentError, "Original file not found: #{original_path}"
          end
          item = held
          # Nor is one that took the path after the writer opened another
          # there: a version number alone would match the newcomer's.
          if base_item_id.present? && base_item_id.to_s != item.id.to_s
            raise VersionGuard::Stale.new(item, item.current_version)
          end
          VersionGuard.hold!(item, base_version)
          target = ensure_subfolder!(folder, segments)
          relocate = -> { item.update!(folder: target, name: filename) }
          # A link to the file, or a relative one in it, names its path, and
          # is kept true as a move's is: the file's own in the body written
          # below (LinkRewriter#own_body).
          if !from_git_sync && (target.id != item.folder_id || filename != item.name)
            rewriter = LinkRewriter.new(item, user: user, source: source, own: true)
            rewriter.around(&relocate)
            body = rewriter.own_body(body) unless item.kind == "attachment"
          else
            relocate.call
          end
          write_support_file!(item, canonical_body_for(folder, item, body),
            content_type: content_type, user: user, source: source)
          prune_empty_folders!(folder, source_folder) if source_folder.id != target.id

          SkillIndexer.apply!(folder)
          Skill.facade_from(folder)
        end
      end
      LibraryChanges.tree_changed(library: folder.library)
      result
    end

    # Remove an entire directory (a child folder and its subtree). Archived,
    # as anything else a person removes from a library is: the rows and their
    # versions are kept, so a restore of the skill to a time before brings
    # the directory back (FolderRestorer). A sync's removal is the
    # repository's, and deletes.
    def delete_directory!(skill_id:, directory:, user: nil, source: "editor", from_git_sync: false)
      folder = nil
      result = writing(skill_id, user: user, source: source, from_git_sync: from_git_sync) do
        Folder.transaction do
          folder = Folder.active.skills.find(skill_id)
          segments = directory.to_s.chomp("/").split("/")
          target = find_subfolder(folder, segments) if segments.any?
          RoleGuard.authorize!(folder.library, :archive, actor: user, record: target || folder) unless from_git_sync
          MirrorReadOnly.assert_accepts!(folder, from_git_sync: from_git_sync)
          raise ArgumentError, "Directory is required" if segments.empty?
          raise ArgumentError, "Directory not found: #{directory}" unless target

          parent = target.parent
          from_git_sync ? target.destroy! : target.archive!(user: user, source: source)
          prune_empty_folders!(folder, parent) if parent && parent.id != folder.id

          SkillIndexer.apply!(folder)
          Skill.facade_from(folder)
        end
      end
      LibraryChanges.tree_changed(library: folder.library)
      result
    end

    # Remove a support file from the skill's subtree: archived with its
    # versions, as a directory is (#delete_directory!).
    def delete_file!(skill_id:, file_path:, user: nil, source: "editor", from_git_sync: false)
      folder = nil
      result = writing(skill_id, user: user, source: source, from_git_sync: from_git_sync) do
        Folder.transaction do
          folder = Folder.active.skills.find(skill_id)
          parent_folder, item = locate_file(folder, file_path)
          RoleGuard.authorize!(folder.library, :archive, actor: user, record: item || folder) unless from_git_sync
          MirrorReadOnly.assert_accepts!(folder, from_git_sync: from_git_sync)

          raise ArgumentError, "Cannot delete #{SKILL_MD}" if file_path == SKILL_MD

          raise ArgumentError, "File not found: #{file_path}" unless item

          if from_git_sync
            item.destroy!
          else
            ContentItem.kind_class(item.kind, :manager_class).archive!(item_id: item.id, user: user, source: source,
              broadcast: false)
          end
          prune_empty_folders!(folder, parent_folder) if parent_folder.id != folder.id

          SkillIndexer.apply!(folder)
          Skill.facade_from(folder)
        end
      end
      LibraryChanges.tree_changed(library: folder.library)
      result
    end

    # One file inside a skill, by its path within the skill — the read side of
    # every write in this class, resolved the same way: folder rows, then the
    # item in the last one. Returns nil when nothing is there, and loads no
    # other support file's bytes to answer a question about one of them.
    def find_file(skill_id:, path:)
      folder = Folder.active.skills.find(skill_id)
      locate_file(folder, path).last
    end

    # One directory inside a skill, by its path within the skill. Nil when
    # nothing is there; the skill's own folder for a blank path.
    def find_directory(skill_id:, path:)
      folder = Folder.active.skills.find(skill_id)
      find_subfolder(folder, path.to_s.chomp("/").split("/"))
    end

    # Where a file written under `directory` lands, as far as it exists yet:
    # the deepest folder on that path, the skill's own for a blank one. It is
    # what a new file's role is asked of (see the class comment).
    def destination_for(skill_id:, directory:)
      folder = Folder.active.skills.find(skill_id)
      deepest_subfolder(folder, directory.to_s.chomp("/").split("/"))
    end

    # Remove now-empty intermediate folders between `from` and the skill root:
    # an empty directory is not part of a skill. One that still holds
    # archived rows is archived with them rather than deleted, so they and
    # their versions are kept and can come back with it.
    def prune_empty_folders!(skill_folder, from)
      node = from
      while node && node.id != skill_folder.id
        break if node.content_items.active.exists? || node.children.active.exists?
        parent = node.parent
        holds_archived = node.content_items.exists? || node.children.exists?
        holds_archived ? node.update!(is_archived: true) : node.destroy!
        node = parent
      end
    end

    private

    # SKILL.md is a file in the skill and is edited like one. What is stored is
    # the canonical form of what was typed: `name` forced back to the folder's,
    # the frontmatter keys in their usual order. That is what lets the manifest
    # be edited raw without it drifting from the folder it describes — and it is
    # the same canonicalization a mirror's sync already applies, so a local edit and an
    # upstream one produce the same bytes for the same content.
    #
    # Everything else passes through untouched.
    def canonical_body_for(folder, item, body)
      return body if body.nil?
      return body unless item.folder_id == folder.id && item.name.casecmp(SKILL_MD).zero?

      SkillMd.canonicalize(body.to_s, name: folder.name)
    end

    # Store new content for a support file, or nothing at all.
    #
    # Through the service that owns the kind rather than a version write open-
    # coded here, which would skip the license rule, the frontmatter handling
    # and the index the real path applies. With no body the service is still
    # called and still reindexes: the row has just moved, so its cached path is
    # stale either way. What it does not do is write a version, because nothing
    # about the file's content changed.
    def write_support_file!(item, body, user:, source:, content_type: nil)
      content = body.nil? ? {} : content_args_for(item, body, content_type)
      ContentItem.kind_class(item.kind, :manager_class).update!(
        item_id: item.id, user: user, source: source, **content
      )
    end

    # The same bytes, named the way each kind's service names them: a note takes
    # text, an attachment takes a stream and its length.
    #
    # content_type is the dropped file's own, and is worth carrying: the name is
    # deliberately kept across a replacement, so without it a PDF dropped onto a
    # file called diagram.png would be typed image/png from that name.
    def content_args_for(item, body, content_type = nil)
      return {body: body.to_s} unless item.kind == "attachment"

      {io: StringIO.new(body.to_s), byte_size: body.to_s.bytesize,
       content_type: content_type}.compact
    end

    # A support file follows the same rule as every other file in the library:
    # markdown is a note, anything else is an attachment.
    def create_support_file!(skill_folder, target_folder, filename, body, user:, source:)
      unless ContentItem.markdown_name?(filename)
        return AttachmentManager.create!(
          library: skill_folder.library, folder: target_folder, name: filename,
          user: user, io: StringIO.new(body.to_s), byte_size: body.to_s.bytesize,
          source: source, broadcast: false
        ).item
      end

      NoteManager.create!(
        library: skill_folder.library, folder: target_folder, name: filename,
        user: user, body: body.to_s, source: source, broadcast: false
      ).item
    end

    # Resolve "dir/sub/file.md" within the skill subtree → [parent_folder, item].
    # Returns [folder, nil] when the file is missing.
    def locate_file(skill_folder, path)
      parts = path.to_s.split("/")
      filename = parts.pop
      parent = parts.empty? ? skill_folder : find_subfolder(skill_folder, parts)
      return [parent, nil] unless parent

      [parent, parent.content_items.active.where("lower(name) = ?", filename.to_s.downcase).first]
    end

    def find_subfolder(skill_folder, segments)
      segments.reduce(skill_folder) do |node, segment|
        found = node&.children&.active&.where("lower(name) = ?", segment.downcase)&.first
        return nil unless found
        found
      end
    end

    # The deepest folder on the path that exists: the skill's own when the
    # first segment is new.
    def deepest_subfolder(skill_folder, segments)
      segments.reduce(skill_folder) do |node, segment|
        node.children.active.where("lower(name) = ?", segment.downcase).first || (break node)
      end
    end

    def ensure_subfolder!(skill_folder, segments)
      segments.reduce(skill_folder) do |node, segment|
        node.children.active.where("lower(name) = ?", segment.downcase).first ||
          Folder.create!(library: skill_folder.library, parent: node, name: segment)
      end
    end

    # The rules are the models' (ContentItem.skill_file_name_error,
    # Folder.skill_directory_segment_error); this only turns them into the
    # ArgumentError the file form shows.
    def validate_filename!(filename)
      message = ContentItem.skill_file_name_error(filename)
      raise ArgumentError, message if message
    end

    # A blank directory is the skill's own root, which is a real place: SKILL.md
    # lives there, and so does the README.md a mirrored repository keeps beside it.
    # Refusing blank would make every root-level file uneditable and
    # uncreatable while the directory picker offers "(root)" as a choice.
    def validate_directory!(directory)
      directory.to_s.chomp("/").split("/").each do |segment|
        message = Folder.skill_directory_segment_error(segment)
        raise ArgumentError, message if message
      end
    end
  end
end
