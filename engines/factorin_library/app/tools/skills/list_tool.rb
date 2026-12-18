# frozen_string_literal: true

module Skills
  # The skill catalog: what this library can already do.
  #
  # Distinct from factorin_list, which answers where things sit. A skill is a
  # Folder that may live at any depth under any parent, so there is no folder to
  # scope to — finding them that way would mean already knowing where each one
  # is. This reads SkillIndex, one row per skill, which is the same projection
  # the web UI's skill page and the dashboard already list from.
  #
  # The description is the point of the listing: a name says what a skill is
  # called, and only the description says what it is for.
  #
  # The description also says what NOT to do with one, because this is the tool
  # where the wrong idea starts: a connected model that finds skills reaches for
  # the behavior it knows from its own client and tries to install them.
  # FactorinLibrary::LibraryAccess says the same at initialize; it is repeated here
  # because a model reads the description of the tool it is about to call, and
  # may never have been shown the instructions at all.
  class ListTool < FactorinLibrary.parent_tool
    # Skills are far fewer than files, but a catalog still lands in a context
    # window, so it is bounded like every other listing here.
    MAX_RESULTS = 100

    namespaced_tool_name "list_skills"
    required_scope "content:read"
    title "List skills in #{FactorinLibrary::Brand::NAME} library"
    description "List the skills in the user's #{FactorinLibrary::Brand::NAME} library — each with its description, its path, the size of its SKILL.md, and the folder id that addresses it. Skills can sit anywhere, so this finds them all regardless of where they live. Pass min_skill_md_bytes to find manifests that have grown too large to keep loading in full. factorin_read returns a skill's SKILL.md and file list, so a skill can be followed from the library, which holds the one current copy. factorin_move renames or moves one."
    annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
    input_schema(
      properties: {
        library: library_property,
        query: {type: "string", description: "Case-insensitive substring; matches a skill's name, description or path"},
        min_skill_md_bytes: {
          type: "integer",
          description: "Only skills whose SKILL.md is at least this many bytes. A manifest is loaded in full every time its skill is used, so this is how you find the ones worth fanning out into reference files."
        },
        limit: {type: "integer", description: "Maximum skills to return (default and maximum #{MAX_RESULTS})"}
      },
      required: []
    )

    def self.call(server_context:, library: nil, query: nil, limit: nil, min_skill_md_bytes: nil)
      authorize_read!(server_context)
      recover(server_context) do
        found = server_context.library!(library)
        capped = (limit || MAX_RESULTS).to_i.clamp(1, MAX_RESULTS)
        # One over the cap, so truncation is known without a second count query.
        rows = catalog(server_context, found, query, min_skill_md_bytes).limit(capped + 1).to_a
        text(render(rows, capped, query))
      end
    end

    class << self
      private

      # Exactly the skills in this library — which is exactly what
      # factorin_list's tree shows, since that is library-scoped too. A catalog
      # listing things the other tool cannot reach would be a trap.
      #
      # Other libraries' skills are not listed, whatever a host shares between
      # libraries: a skill is in the library its folder is in. Archived rows
      # are dropped.
      # A custom member's catalog is the skills in the folders their grants
      # name (ReachableLibraries#index_rows), as their tree is.
      def catalog(ctx, library, query, min_skill_md_bytes)
        scope = ctx.reachable.index_rows(SkillIndex.active.where(library_id: library.id), library, by: :folder_id)
        # Biggest first when asking about size — the question is which manifests
        # are worst, and the answer should not need re-sorting.
        scope = if min_skill_md_bytes
          scope.where(skill_md_byte_size: min_skill_md_bytes..).order(skill_md_byte_size: :desc)
        else
          scope.order(:path)
        end
        return scope if query.blank?

        like = "%#{ActiveRecord::Base.sanitize_sql_like(query.to_s.strip)}%"
        scope.where("name ILIKE :q OR description ILIKE :q OR path ILIKE :q", q: like)
      end

      def render(rows, capped, query)
        if rows.empty?
          return query.present? ? "No skills match #{query.inspect}." : "This library holds no skills."
        end

        lines = rows.first(capped).flat_map do |skill|
          # Same shape factorin_list prints, so the id reads the same in both.
          ["#{skill.path}  (skill folder #{skill.folder_id}, SKILL.md #{skill.skill_md_byte_size} bytes)",
            "  #{skill.name}: #{skill.description.to_s.squish}"]
        end
        lines << "(more than #{capped} skills — narrow with query)" if rows.size > capped
        lines.join("\n")
      end
    end
  end
end
