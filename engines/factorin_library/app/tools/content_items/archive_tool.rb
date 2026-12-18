# frozen_string_literal: true

module ContentItems
  # Archives a file, a folder or a skill. This is the library's "delete"
  # everywhere a person can reach it: the rows and their whole version history
  # stay, so the model cannot destroy work, only take it out of the tree. A
  # folder takes its subtree with it.
  class ArchiveTool < FactorinLibrary.parent_tool
    namespaced_tool_name "archive"
    required_scope "content:write"
    title "Archive file or folder in #{FactorinLibrary::Brand::NAME} library"
    description "Archive a file, folder or skill in the user's #{FactorinLibrary::Brand::NAME} library; a folder or skill takes everything inside it. " \
      "This is the library's \"delete\": it leaves the library, but nothing is destroyed and its history is kept. " \
      "For a file, send base_version, the version factorin_read returned: if the file has changed since, it is not archived."
    annotations(read_only_hint: false, destructive_hint: true, idempotent_hint: true, open_world_hint: false)
    input_schema(
      properties: {
        id: {type: "string", description: "UUID of the file, folder or skill to archive"},
        base_version: base_version_property
      },
      required: ["id"]
    )

    def self.call(id:, server_context:, base_version: nil)
      authorize_write!(server_context)
      recover(server_context) do
        row = server_context.find_row!(id)
        server_context.audit.target = row
        writable_library!(server_context, of: row)
        if row.is_a?(Folder)
          refuse_base_version!(row, base_version)
          FolderManager.archive!(folder_id: row.id, **server_context.written_by)
          text("Archived #{row.skill? ? "skill" : "folder"} #{row.id}: #{row.path}")
        else
          ContentItem.kind_class(row.kind, :manager_class).archive!(
            item_id: row.id, base_version: base_version, **server_context.written_by
          )
          text("Archived #{row.kind} #{row.id}: #{row.path}")
        end
      end
    end
  end
end
