# frozen_string_literal: true

module ContentItems
  # The one way to read anything in a library: a file or a skill by id, or
  # whatever a path or a link names. One tool rather than three (read by id,
  # read an attachment, resolve a link), so the model need not know which half
  # of the content model it is holding before it can ask: it asks once, and
  # the answer says what it got.
  #
  # A note, a prompt or a skill file comes back with its `payload`, which is
  # what factorin_write takes: read, change, write back. An attachment comes
  # back as its bytes (Attachments::Reader). A skill comes back as its SKILL.md
  # and the list of its files. A folder has nothing to read and says so.
  #
  # A file comes back with its `version`, the number of the version read,
  # which is what a write sends back as `base_version` so it lands only on
  # what was read (VersionGuard). `version` as an argument reads an earlier
  # one, by the number factorin_history lists: whoever reads a file reads how
  # it got there (ContentAccess#histories?).
  #
  # Paths resolve through ContentLinkResolver: from the origin file a link was
  # written in, then from the library.
  #
  # This is the library's own read. A host that keeps more beside a library
  # serves a subclass under the same name that reaches it too, and replaces
  # this one in the manifests it serves.
  class ReadTool < FactorinLibrary.parent_tool
    DESCRIPTION = "Read a file or skill in the user's #{FactorinLibrary::Brand::NAME} library, by id or by path. " \
      "A note, prompt or skill file returns its payload, which is what factorin_write takes back, and its version, " \
      "which factorin_write, factorin_move and factorin_archive take as base_version so a change made since is not overwritten. " \
      "With version, it returns an earlier version of the file, as factorin_history numbers them. " \
      "An image returns as an image, a text file as its text in content, and any other attachment as base64 in " \
      "content_base64 up to #{ActiveSupport::NumberHelper.number_to_human_size(Attachments::Reader::LINK_THRESHOLD)}, " \
      "or above that as a short-lived download URL where the library's storage hands one out. " \
      "A skill returns its SKILL.md and the names of its files. " \
      "A path may be a library path ('Prompts/Setup library.md'), a bare file name, or a link exactly as written inside a file."
    # A file's earlier version, by number. A host whose read takes a version
    # of something else under the same argument widens this.
    VERSION_PROPERTY = {
      type: "integer", minimum: 1,
      description: "An earlier version of the file to read, by its number as factorin_history lists it. Omit for the current version."
    }.freeze
    PROPERTIES = {
      id: {type: "string", description: "UUID of a file or skill, as factorin_list, factorin_search or factorin_list_skills printed it. Send this or path, not both."},
      path: {type: "string", description: "A library path, a bare file name, or a link as written inside a file, relative ones included ('../Notes/plan.md'). Send this or id, not both."},
      origin_id: {type: "string", description: "UUID of the file a relative link was written in, which is what it is relative to. Only with path."},
      version: VERSION_PROPERTY,
      library: library_property
    }.freeze
    KINDS = %w[note prompt attachment skill folder].freeze
    # Every answer names what it is and where; the rest depends on the kind.
    # Loose on purpose: one schema covers a note's payload, an attachment's
    # bytes or download link, a skill's file list and a folder's refusal.
    OUTPUT_PROPERTIES = {
      id: {type: "string"},
      name: {type: "string"},
      path: {type: "string"},
      version: {type: "integer", description: "The number of the version read. Send it back as base_version when you write, move or archive the file."},
      current_version: {type: "integer", description: "With an earlier version: the number of the file's current one"},
      payload: {type: "object", description: "What factorin_write takes back"},
      content_type: {type: "string"},
      byte_size: {type: "integer"},
      content: {type: "string", description: "A text attachment's text"},
      content_base64: {type: "string"},
      download_url: {type: "string"},
      expires_in_seconds: {type: "integer"},
      label: {type: ["string", "null"]},
      files: {type: "array", items: {type: "string"}},
      body: {type: ["string", "null"]},
      note: {type: "string"},
      lfs: {type: "boolean"},
      backlinks: {type: "integer", description: "How many files you can reach link to this one. factorin_links lists them."}
    }.freeze
    ANNOTATIONS = {read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false}.freeze

    namespaced_tool_name "read"
    required_scope "content:read"
    title "Read file in #{FactorinLibrary::Brand::NAME} library"
    description DESCRIPTION
    annotations(ANNOTATIONS)
    input_schema(properties: PROPERTIES)
    output_schema(properties: {kind: {type: "string", enum: KINDS}, **OUTPUT_PROPERTIES}, required: %w[kind path])

    def self.call(server_context:, id: nil, path: nil, origin_id: nil, library: nil, version: nil)
      authorize_read!(server_context)
      with_read_budget(server_context) do
        recover(server_context) { read(server_context, id, path, origin_id, library, version) }
      end
    end

    class << self
      private

      def read(ctx, id, path, origin_id, library, version = nil)
        if id.present? == path.present?
          raise ArgumentError, "send id or path, exactly one"
        end

        id.present? ? by_id(ctx, id, library, version) : by_path(ctx, path, origin_id, library, version)
      end

      # A `library` sent beside the id must be the one the id is in, the same
      # refusal a path read gets from ToolContext#library!.
      # A row the person may read outside the libraries they reach
      # (ToolContext#references) answers to no `library` argument.
      def by_id(ctx, id, slug, version = nil)
        row = ctx.find_row!(id)
        ctx.audit.target = row
        ctx.library!(slug, of: row)
        respond(ctx, row, version)
      rescue ActiveRecord::RecordNotFound
        row = ctx.references.find(id) or raise
        ctx.audit.target = row
        respond(ctx, row, version)
      end

      def by_path(ctx, path, origin_id, slug, version = nil)
        # The origin file is the address; `library` is the address of last
        # resort. When both are given they must agree — ToolContext#library!
        # is where that is decided for every tool. A link inside a row the
        # context's references cover resolves from its file, in its library.
        shelf = ctx.references
        origin = origin_id.present? ? origin!(ctx, shelf, origin_id) : nil
        library = shelf.covers?(origin) ? origin.library : ctx.library!(slug, of: origin)
        result = lookup(ctx, library, origin, path)

        target = result && (result[:content_item] || result[:folder])
        if !ContentAccess.link_viewable?(ctx.current_user, result) && !shelf.covers?(target)
          raise ActiveRecord::RecordNotFound, "nothing in the library matches #{path.inspect}. factorin_list shows everything you can reach."
        end

        respond_to_lookup(ctx, result, version)
      end

      def origin!(ctx, shelf, id)
        ctx.find_content!(id)
      rescue ActiveRecord::RecordNotFound
        row = shelf.find(id)
        row.is_a?(ContentItem) ? row : raise
      end

      def lookup(_ctx, library, origin, path)
        result = origin && ContentLinkResolver.lookup(origin: origin, link_target_path: path)
        result || (ContentLinkResolver.lookup_from_library(library: library, link_target_path: path) if library)
      end

      def respond_to_lookup(ctx, result, version = nil)
        target = result[:content_item] || result[:folder]
        ctx.audit.target = target
        respond(ctx, target, version)
      end

      def respond(ctx, row, version = nil)
        if row.is_a?(Folder)
          raise ArgumentError, "version is a file's; #{row.path} is a #{row.skill? ? "skill" : "folder"}. Read one of its files by version instead." if version.present?

          return folder_response(row)
        end

        item_response(ctx, row, version)
      end

      # The file as it stands, or as the version asked for. Either way the
      # answer names the version it is, and an earlier one names the current
      # one beside it, so the reader knows it is not holding the file as it is.
      #
      # An earlier version is history, and history is asked of the file
      # (ContentAccess#histories?). A row read through the context's
      # references is read as it stands and no further back: what it said
      # before it was offered is its library's own.
      def item_response(ctx, item, number = nil)
        current = item.current_version
        version = number.present? ? version_of!(ctx, item, number) : current
        versions = {version: version.version_number}
        versions[:current_version] = current.version_number unless version.version_number == current.version_number
        return Attachments::Reader.call(item, version: version, described: versions) if item.kind == "attachment"

        json({kind: item.kind, id: item.id, name: item.name, path: item.path, **versions,
              backlinks: backlinks(ctx, item), payload: item.to_facade(version: version).payload})
      end

      # The files linking here that the reader reaches (ContentLink), each
      # once however many of its links name this one.
      def backlinks(ctx, record) = ContentLink.to(record).written_in(ctx.content_scope).distinct.count(:source_id)

      def version_of!(ctx, item, number)
        unless ContentAccess.for(ctx.current_user, item).histories?
          raise ArgumentError, "#{item.path} is read as it stands: its earlier versions are its own library's. Omit version."
        end

        item.content_versions.in_history.find_by(version_number: Integer(number.to_s, 10, exception: false)) ||
          raise(ActiveRecord::RecordNotFound, "#{item.path} has no version #{number}. factorin_history lists its versions.")
      end

      def folder_response(folder)
        unless folder.skill?
          return json({kind: "folder", id: folder.id, name: folder.name, path: folder.path,
                       note: "A folder has no contents to read. factorin_list shows what is in it."})
        end

        skill = Skill.facade_from(folder)
        files = skill.files
        json({
          kind: "skill",
          id: folder.id,
          name: skill.name,
          label: skill.label,
          path: skill.path,
          files: files.keys.sort,
          body: files["SKILL.md"]
        })
      end
    end
  end
end
