# frozen_string_literal: true

module ContentItems
  # Renames and/or moves anything in a library: a file of any kind, a folder,
  # or a skill, which is a folder. One tool across the content model's seam,
  # because a model holding a skill's id has no way to know which side of that
  # seam it is on: the id decides.
  #
  # A file goes through ContentItemManager::Base's generic helpers (the same
  # ones every surface that moves a file uses), so the tool never has to know whether it is
  # holding a note, a prompt or an attachment. A folder goes through
  # FolderManager#update!, which takes the name and the parent in one write so
  # the cached-path rewrite over the subtree runs once. Renaming a file writes
  # no new version: the name lives on the row, not in the payload.
  class UpdateTool < FactorinLibrary.parent_tool
    namespaced_tool_name "move"
    required_scope "content:write"
    title "Move or rename file or folder in #{FactorinLibrary::Brand::NAME} library"
    description "Rename a file, folder or skill in the user's #{FactorinLibrary::Brand::NAME} library, move it into a different folder, or both. " \
      "A folder or skill moves with everything inside it. For a file, send base_version, the version factorin_read returned: " \
      "if the file has changed since, nothing is moved. To change what is inside a file, use factorin_write."
    annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
    input_schema(
      properties: {
        id: {type: "string", description: "UUID of the file, folder or skill to change"},
        name: {type: "string", description: "New name (omit to keep the current one)"},
        folder_id: {type: "string", description: "UUID of the folder to move it into, as factorin_list printed it (omit to leave it where it is)"},
        move_to_root: {type: "boolean", description: "Move it to the library root instead of into a folder"},
        base_version: base_version_property
      },
      required: ["id"]
    )

    def self.call(id:, server_context:, name: nil, folder_id: nil, move_to_root: nil, base_version: nil)
      authorize_write!(server_context)
      recover(server_context) do
        row = server_context.find_row!(id)
        if row.is_a?(Folder)
          refuse_base_version!(row, base_version)
          move_folder(server_context, row, name:, folder_id:, move_to_root:)
        else
          move_item(server_context, row, name:, folder_id:, move_to_root:, base_version:)
        end
      end
    end

    class << self
      private

      def move_item(ctx, item, name:, folder_id:, move_to_root:, base_version: nil)
        ctx.audit.target = item
        library = writable_library!(ctx, of: item)
        service = ContentItem.kind_class(item.kind, :manager_class)

        moving = move_to_root || folder_id.present?
        if moving
          folder = move_to_root ? nil : ctx.resolve_folder!(folder_id)
          if folder && folder.library_id != item.library_id
            raise ArgumentError, "folder #{folder.id} is in another library; a file cannot move between libraries"
          end
          writable_destination!(ctx, library, folder)
        end

        # A move with a rename is one change: both land or neither does, in
        # one transaction that holds the file from the version check to the
        # last write, and it is announced once, after the commit. A name
        # taken where the file was going leaves it where it was. Under a
        # mirror the host writes back it is one write to the repository too
        # (MirrorReadOnly.write, which each call below joins).
        both = moving && name.present?
        MirrorReadOnly.write(of: item, into: (folder if moving), **ctx.written_by) do
          ContentItem.transaction do
            if moving
              service.move_to_folder!(item_id: item.id, folder: folder, base_version: base_version, broadcast: !both,
                **ctx.written_by)
              # The version was checked where the move began, and the move may
              # itself write one (a prompt's skill paths follow it), so the
              # rename below is not asked again.
              base_version = nil
            end

            # Kept separate from the move: a rename is a payload-less update, and
            # move_to_folder! deliberately does not take a name. No version is
            # written — the merged payload is identical, so coalesce_or_create!
            # returns the current version untouched.
            if name.present?
              service.update!(item_id: item.id, name: name, base_version: base_version, broadcast: !both,
                **ctx.written_by)
            end
          end
        end
        LibraryChanges.tree_changed(library: library) if both

        text("#{item.kind.capitalize} #{item.id} is now #{item.reload.path}")
      end

      # Absent leaves the folder where it is; move_to_root is the root, which
      # FolderManager spells `parent: nil`.
      def move_folder(ctx, folder, name:, folder_id:, move_to_root:)
        ctx.audit.target = folder
        library = writable_library!(ctx, of: folder)
        options = {}
        if move_to_root
          writable_destination!(ctx, library, nil)
          options[:parent] = nil
        elsif folder_id.present?
          parent = ctx.find_folder!(folder_id)
          if parent.library_id != folder.library_id
            raise ArgumentError, "folder #{parent.id} is in another library; a folder cannot move between libraries"
          end
          writable_destination!(ctx, library, parent)
          options[:parent] = parent
        end

        updated = FolderManager.update!(folder_id: folder.id, name: name, **ctx.written_by, **options)
        text("#{updated.skill? ? "Skill" : "Folder"} #{updated.id} is now #{updated.reload.path}")
      end
    end
  end
end
