# frozen_string_literal: true

module ContentItems
  # Creates anything new in a library: a note, a prompt, a skill or a folder.
  # One verb, one tool, the way factorin_write, factorin_move and
  # factorin_archive treat what they act on. Three tools — create,
  # create_skill, create_folder — would take the same library, folder_id and
  # name, and a model would have to pick between them for one gesture while
  # every connected host paid for three entries in its tool list.
  #
  # The kind decides what else applies, and anything that does not apply to it
  # is refused by name rather than ignored: a prompt alone takes schemas, a
  # skill alone takes a description, and a folder takes no body.
  #
  # A note and a prompt are the same row read two ways (NoteManager,
  # PromptManager). A skill is a folder with its SKILL.md child, and
  # SkillManager owns that shape, the kebab-case name and the skill index. A
  # folder is FolderManager's, which owns the cached path. A file belongs to a
  # library and sits in a folder, at the root unless the call names a folder.
  class CreateTool < FactorinLibrary.parent_tool
    KINDS = %w[note prompt skill folder].freeze

    namespaced_tool_name "create"
    required_scope "content:write"
    title "Create in #{FactorinLibrary::Brand::NAME} library"
    description "Create a note, prompt, skill or folder in the user's #{FactorinLibrary::Brand::NAME} library, at the root or in folder_id. " \
      "A note is something to read; a prompt is an instruction to run later, and may carry JSON Schemas for its inputs and output; " \
      "a skill is a folder holding a SKILL.md manifest, a reusable capability an agent can follow again; " \
      "a folder's id goes in folder_id to put things in it. For an image or other binary file use factorin_write_attachment."
    annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: false, open_world_hint: false)
    input_schema(
      properties: {
        kind: {type: "string", enum: KINDS, description: "What to create: note, prompt, skill or folder"},
        library: library_property,
        folder_id: {type: "string", description: "UUID of the folder to create it in (defaults to the library root)"},
        name: {type: "string", description: "As a person would type it: a file name for a note or prompt (\"Release notes.md\"), a folder name, or a skill name, which is normalized to kebab-case (\"pdf-extraction\")"},
        body: {type: "string", description: "Markdown body: the note, the prompt's text, or a skill's SKILL.md instructions. Not for a folder. #{FactorinLibrary::MarkdownStyle::PROSE_HINT}"},
        description: {type: "string", description: "Skills only, and required for one: what the skill does and when to use it, which is what a model reads when deciding to invoke it"},
        input_schema: {type: "object", description: "Prompts only: JSON Schema for the prompt's inputs"},
        output_schema: {type: "object", description: "Prompts only: JSON Schema for the prompt's structured output"},
        message: message_property
      },
      required: ["kind", "name"]
    )

    def self.call(kind:, name:, server_context:, library: nil, folder_id: nil, body: nil,
      description: nil, input_schema: nil, output_schema: nil, message: nil)
      authorize_write!(server_context)
      recover(server_context) do
        kind = kind.to_s
        raise ArgumentError, "kind must be one of #{KINDS.join(", ")}" unless KINDS.include?(kind)
        refuse_misplaced!(kind, body: body, description: description, schemas: input_schema || output_schema)

        folder = server_context.resolve_folder!(folder_id)
        target = writable_library!(server_context, library, into: folder)
        created = create!(kind, server_context, target, folder, name: name, body: body, description: description,
          input_schema: input_schema, output_schema: output_schema, message: message)
        server_context.audit.target = created
        text("Created #{kind} #{created.id}: #{created.path}")
      end
    end

    class << self
      private

      def refuse_misplaced!(kind, body:, description:, schemas:)
        if schemas && kind != "prompt"
          raise ArgumentError, "only a prompt takes input_schema or output_schema; create a prompt instead"
        end
        raise ArgumentError, "a skill needs a description: what it does and when to use it" if kind == "skill" && description.blank?
        raise ArgumentError, "only a skill takes a description" if description.present? && kind != "skill"
        raise ArgumentError, "a folder takes no body" if body.present? && kind == "folder"
      end

      def create!(kind, ctx, library, folder, name:, body:, description:, input_schema:, output_schema:, message:)
        written_by = ctx.written_by(message: message)
        case kind
        when "folder"
          FolderManager.create!(library: library, parent: folder, name: name, user: ctx.current_user)
        when "skill"
          SkillManager.create!(library: library, folder: folder, name: name, description: description, body: body, **written_by)
        when "prompt"
          PromptManager.create!(library: library, folder: folder, name: name, body: body, **written_by,
            # The MCP gem parses JSON with symbolize_names: true; the schema
            # validators and the stored payload both want string keys.
            input_schema: input_schema&.deep_transform_keys(&:to_s),
            output_schema: output_schema&.deep_transform_keys(&:to_s))
        else
          NoteManager.create!(library: library, folder: folder, name: name, body: body, **written_by)
        end
      end
    end
  end
end
