# frozen_string_literal: true

module ContentVersions
  # A file's history, newest first: every version with its number, when it was
  # written, the person, the surface it came through, what a host knows about
  # the writer beyond those (ContentVersion#attribution_details), the message
  # it was saved with and the size of the change. It is what a person reads on
  # the file's history tab, handed to a model.
  #
  # History goes with reading (ContentAccess#histories?): the file is found
  # in what the person reaches, so whoever reads it reads how it got there,
  # and nobody else learns it exists.
  #
  # The numbers are what the other tools take: factorin_read with `version`
  # reads one, and factorin_write with `restore_version` rolls back to one. A
  # page at a time, by a cursor on the version number, so a long history is
  # never loaded whole.
  class HistoryTool < FactorinLibrary.parent_tool
    DEFAULT_LIMIT = 20
    MAX_LIMIT = 50

    namespaced_tool_name "history"
    required_scope "content:read"
    title "List versions of file in #{FactorinLibrary::Brand::NAME} library"
    description "List the versions of a file in the user's #{FactorinLibrary::Brand::NAME} library, newest first: " \
      "each with its number, when it was written, who wrote it and through what, its message and how many lines it changed. " \
      "Use it to say what changed in a file and who changed it. " \
      "factorin_read with version reads one of them, and factorin_write with restore_version rolls the file back to one."
    annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
    input_schema(
      properties: {
        id: {type: "string", description: "UUID of the file, as factorin_read, factorin_list or factorin_search printed it"},
        limit: {type: "integer", minimum: 1, maximum: MAX_LIMIT, description: "Versions to return (default #{DEFAULT_LIMIT}, maximum #{MAX_LIMIT})"},
        before: {type: "integer", minimum: 1, description: "Return versions older than this number: the next_before of the page before"}
      },
      required: ["id"]
    )
    output_schema(
      properties: {
        id: {type: "string"},
        path: {type: "string"},
        current_version: {type: "integer"},
        versions: {
          type: "array",
          items: {
            type: "object",
            properties: {
              version: {type: "integer"},
              at: {type: "string", description: "When it was written, ISO 8601"},
              by: {type: ["string", "null"], description: "The person who wrote it; null for the system's own write"},
              through: {type: "string", description: "What it was written through: the editor, MCP, a sync, a rollback"},
              message: {type: ["string", "null"]},
              lines_added: {type: "integer", description: "Absent for a binary file, whose lines are not counted"},
              lines_removed: {type: "integer"},
              bytes: {type: "integer", description: "An attachment's size in bytes at this version"},
              content_type: {type: "string", description: "An attachment's type at this version"},
              rolled_back_to: {type: "integer", description: "For a rollback: the version it restored"}
            },
            required: %w[version at through]
          }
        },
        next_before: {type: "integer", description: "Send as before for the next page; absent on the last page"}
      },
      required: %w[id path versions]
    )

    def self.call(id:, server_context:, limit: nil, before: nil)
      authorize_read!(server_context)
      recover(server_context) do
        item = server_context.find_content!(id)
        server_context.audit.target = item
        server_context.library!(of: item)

        size = (limit || DEFAULT_LIMIT).to_i.clamp(1, MAX_LIMIT)
        scope = item.content_versions.in_history.includes(*ContentVersion.history_preloads).order(version_number: :desc)
        scope = scope.where(version_number: ...before.to_i) if before.present?
        versions = scope.limit(size + 1).to_a
        more = versions.size > size
        versions = versions.first(size)

        answer = {
          id: item.id, path: item.path, current_version: item.current_version&.version_number,
          versions: versions.map { entry(it, item) }
        }
        answer[:next_before] = versions.last.version_number if more
        json(answer.compact)
      end
    end

    # One version, as the history lists it. A key with nothing to say is left
    # out rather than sent empty.
    #
    # An attachment says its size and type instead: a binary one diffs as
    # those two lines (ContentVersionDiffBuilder), which are no count of
    # anything in the file, so it gives no line counts.
    def self.entry(version, item)
      file = version.payload["file"] if item.kind == "attachment"
      # An attachment that diffs as its type and size has no lines to count.
      size = version.change_size unless file && !ContentVersionDiffBuilder.diffs_as_text?(file)
      {
        version: version.version_number,
        at: version.created_at.iso8601,
        by: version.user&.then { PersonNameHelper.of(it) },
        through: version.source_label,
        **version.attribution_details,
        message: version.message.presence,
        lines_added: size&.fetch(:added),
        lines_removed: size&.fetch(:removed),
        bytes: file&.dig("byte_size"),
        content_type: file&.dig("content_type"),
        rolled_back_to: (version.rollback_version_number if version.source == "rollback")
      }.compact
    end
    private_class_method :entry
  end
end
