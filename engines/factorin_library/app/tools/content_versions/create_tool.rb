# frozen_string_literal: true

module ContentVersions
  # Writes a new version of an existing file: the model revises items in place
  # as it works, rather than anything being read off disk and posted at the
  # end. Each call is a version, with its `message`, unless the context's
  # source is one that coalesces (ContentVersion::COALESCE_WINDOWS), as a
  # host's own agent may be.
  #
  # Two ways to say what changed. `payload` is the COMPLETE schema-valid
  # payload for the item's kind — what factorin_read returned, edited. `edits`
  # is a list of exact replacements in the body, for a change to a long file
  # that would otherwise cost the whole file twice, out and back. Either way
  # ContentVersionImporter validates the result and surfaces failures as text
  # so the model can fix and retry.
  #
  # A third: `restore_version` rolls the file back to an earlier version
  # (ContentItemRestorer), which is a new version too, recording the one it
  # rolled back to.
  #
  # `base_version` is the version the model read. A write over a newer one is
  # refused with nothing written (VersionGuard), so a whole-payload write
  # never silently replaces a change the model has not seen. `edits` are
  # guarded by their own text as well: they are applied to the file as it
  # stands once the write holds it (ContentVersionImporter), so two agents'
  # edits to different lines both stand, and one whose old_text has changed
  # is refused.
  class CreateTool < FactorinLibrary.parent_tool
    namespaced_tool_name "write"
    required_scope "content:write"
    title "Write file in #{FactorinLibrary::Brand::NAME} library"
    description "Save a new version of an existing note, prompt or skill file in the user's #{FactorinLibrary::Brand::NAME} library. " \
      "Send edits to replace exact text in its body, or payload to replace the whole file: " \
      "the payload factorin_read returned, with your changes, since anything left out is removed. " \
      "Send base_version, the version factorin_read returned, with either: if the file has changed since, nothing is written. " \
      "Or send restore_version to roll the file back to an earlier version, as factorin_history numbers them. " \
      "Earlier versions are kept. For an attachment use factorin_write_attachment."
    annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)
    input_schema(
      properties: {
        id: {type: "string", description: "UUID of the file to write"},
        edits: {
          type: "array",
          minItems: 1,
          description: "Replacements in the body, applied in order. Each old_text must appear exactly once; include enough surrounding text to make it unique. Send one of edits, payload or restore_version.",
          items: {
            type: "object",
            additionalProperties: false,
            properties: {
              old_text: {type: "string", minLength: 1, description: "Text in the body now, exactly as factorin_read returned it"},
              new_text: {type: "string", description: "What replaces it (empty to delete it). #{FactorinLibrary::MarkdownStyle::PROSE_HINT}"}
            },
            required: %w[old_text new_text]
          }
        },
        payload: {type: "object", description: "The complete payload: the `payload` object factorin_read returned, with your changes. Send one of edits, payload or restore_version. #{FactorinLibrary::MarkdownStyle::PROSE_HINT}"},
        restore_version: {type: "integer", minimum: 1, description: "Roll the file back to this version, by its number as factorin_history lists it. Saved as a new version; nothing is lost. Send one of edits, payload or restore_version."},
        base_version: base_version_property,
        message: message_property
      },
      required: ["id"]
    )

    def self.call(id:, server_context:, edits: nil, payload: nil, restore_version: nil, base_version: nil, message: nil)
      authorize_write!(server_context)
      recover(server_context) do
        unless [edits, payload, restore_version].compact.one?
          raise ArgumentError, "send edits, payload or restore_version, exactly one"
        end

        item = server_context.find_content!(id)
        server_context.audit.target = item
        writable_library!(server_context, of: item)
        next roll_back(server_context, item, restore_version, base_version, message) if restore_version

        # The MCP gem parses JSON with symbolize_names: true at every nesting level,
        # so payload keys arrive as symbols. Schema validators expect string keys.
        payload = payload ? payload.deep_transform_keys(&:to_s) : ->(held) { edited(held, edits) }
        version = ContentVersionImporter.call(
          content_item: item, payload: payload, base_version: base_version,
          **server_context.written_by(message: message)
        )
        text("Wrote v#{version.version_number} of #{item.kind} #{item.id}")
      end
    end

    # A rollback is the restorer's write, asked as `roll_back` of the role on
    # the file. It keeps the surface it is ("rollback") rather than the
    # tool's, with the person and the host's attribution beside it.
    def self.roll_back(ctx, item, number, base_version, message)
      by = ctx.written_by(message: message)
      version = ContentItemRestorer.call(
        content_item: item, target_version_number: number, base_version: base_version,
        user: by[:user], attribution: by[:attribution], message: by[:message]
      )
      text("Rolled #{item.kind} #{item.id} back to v#{version.rollback_version_number}, as v#{version.version_number}")
    end
    private_class_method :roll_back

    # The current payload with each edit applied to its body. An edit that
    # matches nowhere, or in more than one place, refuses the whole call:
    # guessing which occurrence was meant is how a write lands in the wrong
    # paragraph, and nothing is saved until every edit has found its place.
    def self.edited(item, edits)
      current = item.to_facade.payload
      body = current["body"]
      raise ArgumentError, "#{item.kind} #{item.id} has no body to edit; send payload instead" unless body.is_a?(String)

      edits.each_with_index do |edit, index|
        old_text, new_text = edit.values_at(:old_text, :new_text)
        # A second match is looked for one character on, not after the first
        # match ends: "aa" starts twice in "aaa", and a count of
        # non-overlapping matches would call that unique.
        at = body.index(old_text)
        where = if at.nil? then "is not in the body"
        elsif body.index(old_text, at + 1) then "appears more than once"
        end
        if where
          raise ArgumentError, "edit #{index + 1}: old_text #{where}. " \
            "Copy it exactly from factorin_read, with enough around it to match once. Nothing was saved."
        end
        # Spliced at the match rather than substituted, so new_text is taken
        # literally: no backreferences, no second search.
        body = body[0, at] + new_text + body[(at + old_text.length)..]
      end

      current.merge("body" => body)
    end
    private_class_method :edited
  end
end
