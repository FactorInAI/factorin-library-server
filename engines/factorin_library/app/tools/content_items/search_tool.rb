# frozen_string_literal: true

module ContentItems
  # Searches the library by content and by name — the tool that lets a model
  # find content it has no link to and no name for. Without it the MCP surface
  # could only list the tree and read by id, which is `ls` and `cat` with no
  # `grep`. Ranked by default, best first; `exact` is the literal grep; a
  # frontmatter filter narrows either.
  #
  # Delegates to LibrarySearcher; the tool's own job is scope resolution and
  # rendering the result the way grep would, so the model can decide what to
  # read next without being handed whole files.
  class SearchTool < FactorinLibrary.parent_tool
    namespaced_tool_name "search"
    required_scope "content:read"
    title "Search #{FactorinLibrary::Brand::NAME} library"
    description "Search the user's #{FactorinLibrary::Brand::NAME} library by content and by name, best matches first: " \
      "a file whose name and body are about the words ranks above one that mentions them once. " \
      "Each result comes with its id and the lines that matched, the way grep would; a file whose NAME matches comes back too, " \
      "which is the only way to find an attachment — an image or PDF has no text to search. " \
      "A skill is found as a whole: a match in any of its files returns the skill once, with the file each line is in. " \
      "exact: true finds the query as a literal string instead, unranked. " \
      "frontmatter narrows it to files whose frontmatter carries each key: value given, with or without a query. " \
      "Use it whenever you would otherwise guess at a name or assume something does not exist; " \
      "factorin_links shows what a file links to and what links to it."
    annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
    input_schema(
      properties: {
        query: {type: "string", description: "What to find: words, \"a phrase\", -word to leave one out, or to allow either; case-insensitive. With exact, a literal string. May be omitted with frontmatter."},
        exact: {type: "boolean", description: "Find the query as a literal string (not a regular expression), unranked, like grep. Default false: ranked by relevance."},
        frontmatter: {
          type: "object",
          additionalProperties: {type: ["string", "number", "boolean"]},
          description: "Only files whose frontmatter has each of these key: value pairs (case-insensitive; a list matches when it holds the value), e.g. {\"status\": \"draft\"}"
        },
        library: {type: "string", description: "Slug of one library to search. Omit it to search every reachable library."},
        folder_id: {type: "string", description: "Restrict the search to this folder and everything under it"},
        kinds: {
          type: "array",
          items: {type: "string", enum: LibrarySearcher::KINDS},
          description: "Restrict to these kinds (default: all). note, prompt and attachment are files outside any skill; skill is the skills. Attachments match by name only."
        },
        limit: {type: "integer", description: "Maximum items to return (default and maximum 50)"}
      }
    )
    # The matches as data: each file or skill once, with the library it is in
    # and the lines that matched, or the frontmatter fields; a skill's carry
    # the file they are in. A file matched by name alone has neither.
    output_schema(
      properties: {
        results: {
          type: "array",
          items: {
            type: "object",
            properties: {
              library: {type: "string"},
              id: {type: "string"},
              kind: {type: "string"},
              path: {type: "string"},
              matches: {
                type: "array",
                items: {
                  type: "object",
                  properties: {
                    line: {type: "integer", description: "The body's line the match is on"},
                    field: {type: "string", description: "Instead of a line: the frontmatter field whose value matched"},
                    file: {type: "string", description: "In a skill: the file the match is in, its path inside the skill"},
                    text: {type: "string"}
                  },
                  required: %w[text]
                }
              }
            },
            required: %w[library id kind path matches]
          }
        }
      },
      required: ["results"]
    )

    def self.call(server_context:, query: nil, exact: false, frontmatter: nil, library: nil, folder_id: nil, kinds: nil, limit: nil)
      authorize_read!(server_context)
      recover(server_context) do
        filters = LibrarySearcher.filters(frontmatter)
        raise ArgumentError, "send a query, frontmatter, or both" if query.to_s.strip.empty? && filters.empty?

        # The one tool where `library` is a filter, not an address: with
        # nothing to narrow it, the search spans every reachable library, and
        # each result says which one it came from. A folder narrows it to that
        # folder's library on its own.
        folder = server_context.resolve_folder!(folder_id)
        server_context.audit.target = folder
        libraries = if folder || library.present?
          [server_context.library!(library, of: folder)]
        else
          server_context.reachable.libraries.to_a
        end
        raise ArgumentError, "no library is reachable" if libraries.empty?

        cap = [(limit || LibrarySearcher::MAX_RESULTS).to_i, LibrarySearcher::MAX_RESULTS].min
        per_library = libraries.map do |place|
          LibrarySearcher.new(
            library: place,
            query: query,
            folder: folder,
            kinds: kinds&.map(&:to_s),
            limit: cap,
            items: granted_items(server_context, place),
            folders: granted_folders(server_context, place),
            exact: exact == true,
            frontmatter: filters
          ).call.map { |result| [place, result] }
        end
        results = interleave(per_library).first(cap)

        searched = if folder || library.present?
          "#{libraries.first.name} (library: #{libraries.first.slug})"
        else
          "the libraries this connection reaches: #{server_context.reachable.describe}"
        end
        asked = [query.presence&.inspect, (filters.any? ? "frontmatter #{filters.map { |key, value| "#{key}: #{value}" }.join(", ")}" : nil)].compact.join(" with ")
        json({results: results.map { |(place, result)| structured(place, result) }},
          render(results, asked, label: libraries.many?, searched: searched))
      end
    end

    # Round-robin, not concatenation. Each searcher is capped independently, so
    # appending them and taking the first `cap` lets whichever library sorts
    # first fill the whole answer and the rest contribute nothing — "search
    # everything" that silently searches one. Taking one from each in turn
    # means a library is only crowded out once every other has been heard.
    # Ranking across libraries is not comparable anyway: each score is relative
    # to its own corpus.
    # A member whose role reaches the whole library searches all of it, so
    # nil. A custom member searches only what their grants cover — a member
    # does not mean the whole library.
    def self.granted_items(ctx, library)
      return nil if ctx.reachable.whole?(library)

      ctx.reachable.content_items.where(library_id: library.id)
    end
    private_class_method :granted_items

    # And the folders those grants reach, which decide the skills a match is
    # found as.
    def self.granted_folders(ctx, library)
      return nil if ctx.reachable.whole?(library)

      ctx.reachable.folders.where(library_id: library.id)
    end
    private_class_method :granted_folders

    def self.interleave(lists)
      depth = lists.map(&:length).max || 0
      (0...depth).flat_map { |i| lists.filter_map { |list| list[i] } }
    end
    private_class_method :interleave

    def self.structured(library, result)
      record = result.skill || result.content_item
      {library: library.slug, id: record.id, kind: result.skill? ? "skill" : record.kind, path: record.path,
       matches: result.matches.map do |match|
         where = match.field ? {field: match.field} : {line: match.line_number}
         {**(match.file ? {file: match.file} : {}), **where, text: match.text}
       end}
    end
    private_class_method :structured

    # Results are labeled with their library only when more than one was
    # searched: a single-library answer carries no library labels.
    #
    # An empty answer says where it looked. "No content matches" alone leaves an
    # AI app to guess why, and asked about a library the person does not belong
    # to, it guesses the library is one not yet connected. Naming what was searched
    # says the rest without saying whether any other library exists.
    def self.render(results, asked, label:, searched:)
      return "No content matches #{asked} in #{searched}." if results.empty?

      results.flat_map { |(library, result)|
        record = result.skill || result.content_item
        where = label ? "#{library.slug}:" : ""
        header = "#{where}#{record.path}  (#{result.skill? ? "skill" : record.kind} #{record.id})"
        [header] + result.matches.map { |match|
          file = match.file ? "#{match.file} " : ""
          match.field ? "  #{file}frontmatter #{match.field}: #{match.text}" : "  #{file}#{match.line_number}: #{match.text}"
        }
      }.join("\n")
    end
    private_class_method :render
  end
end
