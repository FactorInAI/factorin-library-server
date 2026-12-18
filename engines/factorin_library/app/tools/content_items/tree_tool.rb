# frozen_string_literal: true

module ContentItems
  # Lists the library tree, so the model can discover items by name or kind
  # before pulling them with factorin_read. Projects through
  # LibraryFolderTreeBuilder — the same projection the app sidebar and exports
  # use.
  #
  # This is the library's own list. A host that keeps more beside a library
  # serves a subclass under the same name that lists it too, and replaces
  # this one in the manifests it serves.
  class TreeTool < FactorinLibrary.parent_tool
    DESCRIPTION = "List what is in the user's #{FactorinLibrary::Brand::NAME} library — folders, skills, notes, prompts and attachments, as a tree. Every line carries the id that addresses it. Narrow it with kinds, or with content_type/min_bytes/max_bytes to ask about attachments — 'every image', 'anything over 5 MB'. Narrowing also drops folders holding nothing you asked for. For what a skill is FOR rather than where it sits, use factorin_list_skills."
    PROPERTIES = {
      library: library_property,
      kinds: {
        type: "array",
        items: {type: "string", enum: LibraryFolderTreeBuilder::SELECTABLE_KINDS},
        description: "Restrict to these kinds (default: everything). Folders left holding nothing are omitted."
      },
      content_type: {
        type: "string",
        description: "Match attachments whose MIME type starts with this, e.g. 'image/' for every image or 'application/pdf' for PDFs. Implies attachments only, since nothing else has one."
      },
      min_bytes: {type: "integer", description: "Only attachments at least this large. Implies attachments only."},
      max_bytes: {type: "integer", description: "Only attachments no larger than this. Implies attachments only."}
    }.freeze
    # The same tree, flat: one entry per line of the text, its path spelled
    # out rather than implied by indentation. A line with no id (a folder
    # inside a skill) has none here either.
    OUTPUT_PROPERTIES = {
      library: {type: "string"},
      entries: {
        type: "array",
        items: {
          type: "object",
          properties: {
            kind: {type: "string"},
            id: {type: "string"},
            path: {type: "string"}
          },
          required: %w[kind path]
        }
      }
    }.freeze
    ANNOTATIONS = {read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false}.freeze

    namespaced_tool_name "list"
    required_scope "content:read"
    title "List files in #{FactorinLibrary::Brand::NAME} library"
    description DESCRIPTION
    annotations(ANNOTATIONS)
    input_schema(properties: PROPERTIES, required: [])
    output_schema(properties: OUTPUT_PROPERTIES, required: %w[library entries])

    def self.call(server_context:, library: nil, kinds: nil, content_type: nil, min_bytes: nil, max_bytes: nil)
      authorize_read!(server_context)
      recover(server_context) do
        tree(server_context, server_context.library!(library), kinds, content_type, min_bytes, max_bytes)
      end
    end

    class << self
      private

      def tree(ctx, library, kinds, content_type, min_bytes, max_bytes)
        tree = LibraryFolderTreeBuilder.new(
          library: library, kinds: kinds&.map(&:to_s),
          content_type: content_type, min_bytes: min_bytes, max_bytes: max_bytes,
          view: VisibleLibrary.for(ctx.current_user, library)
        ).build
        json({library: library.slug, entries: entries(tree[:children])}, render_node(tree).join("\n"))
      end

      def entries(nodes, prefix = "")
        Array(nodes).flat_map do |node|
          path = "#{prefix}#{node[:name]}"
          ref = node[:ref] || {}
          id = ref[:content_item_id] || ((ref[:kind] == "skill") ? ref[:skill_id] : ref[:folder_id])
          entry = {kind: ref[:kind] || node[:type].to_s, id: id, path: path}.compact
          [entry, *entries(node[:children], "#{path}/")]
        end
      end

      def render_node(node, depth = 0)
        lines = ["#{"  " * depth}#{node_label(node)}"]
        (node[:children] || []).each do |child|
          lines.concat(render_node(child, depth + 1))
        end
        lines
      end

      def node_label(node)
        return folder_label(node) if node[:type] == :folder

        ref = node[:ref] || {}
        if ref[:content_item_id]
          "#{node[:name]}  (#{ref[:kind]} #{ref[:content_item_id]})"
        else
          node[:name]
        end
      end

      # Every folder carries its id, and a skill says it is a folder.
      #
      # Both halves matter. Without a folder's id, a destination for
      # factorin_move cannot be discovered from anywhere — and factorin_create
      # with kind folder is no way round it, since naming an existing folder is
      # correctly refused as a duplicate. A skill's id labeled "skill" would
      # read as a record of its own, so the obvious next move would be
      # move_file — and that answers "couldn't find", because a skill is a
      # Folder and never a file.
      # A folder prints the id that addresses IT, or no id at all.
      #
      # A subfolder inside a skill does not fall back to the enclosing skill's
      # id (`folder_id || skill_id`): that is a real id for the wrong record,
      # so moving "that folder" would move the whole skill. Its own id is
      # deliberately withheld too: nothing in FolderManager or Folder
      # refuses to reparent a folder out of its skill, so handing one over would
      # be offering a working way to break the skill. A skill's insides are
      # addressed by path relative to the skill; the skill itself has an id.
      def folder_label(node)
        case node.dig(:ref, :kind)
        when "skill"
          "#{node[:name]}/  (skill folder #{node.dig(:ref, :skill_id)})"
        when "folder"
          id = node.dig(:ref, :folder_id)
          id.present? ? "#{node[:name]}/  (folder #{id})" : "#{node[:name]}/"
        else
          "#{node[:name]}/"
        end
      end
    end
  end
end
