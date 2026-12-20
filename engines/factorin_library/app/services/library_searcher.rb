# frozen_string_literal: true

# Search across a library, by content and by name.
#
# Ranked by default: a full-text match against each file's search document
# (ContentSearchDocument: its name, body and frontmatter, the name weighted
# highest), the query read as a person types one (websearch_to_tsquery:
# words, "a phrase", -not, or), best first by ts_rank_cd. A file that only
# mentions the words once ranks below one whose name and body are about them.
# When the ranking finds nothing, the answer is the literal matches instead,
# so what it cannot see (part of a word, a string with punctuation in it) is
# still found.
#
# `exact: true` is the literal grep: a case-insensitive substring
# scan over the current versions' bodies and the names, with no ranking.
#
# Either way `frontmatter` narrows it to the files whose frontmatter carries
# each `key: value` given (a list value carrying it among its items),
# wherever the file keeps its frontmatter: beside the body in its payload, or
# as a block at the top of the body. With a filter or a kind and no query,
# every file that passes it is an answer, by name.
#
# A skill is found as a whole. Its files are ordinary files, but a match in
# any of them answers with the skill, once, at the rank of its best file, with
# each line labeled by the file it is in (`file`, the path inside the skill).
# The kinds are a file's (note, prompt, attachment) and `skill`: a file kind
# keeps the files outside every skill, and `skill` keeps the skills. Only a
# skill the caller reaches is one here: a file a grant reaches inside a skill
# whose folder it does not is found as the file it is.
#
# Each result says why it matched: the lines that hold a word of the query (a
# ranked match) or the string itself (a literal one), and for a ranked match
# the frontmatter fields holding one (a match with a `field` and no line). A
# file matched by its name alone has none.
#
# Every statement that reads a file asks the scope again: a file moved out of
# the caller's reach between the ranking and the reading of its path or its
# lines is left out, never read because it ranked.
class LibrarySearcher
  # Per-item and overall result caps. A tool response is prompt tokens, so the
  # limit is about the model's attention, not the database's.
  MAX_RESULTS = 50
  MAX_MATCHES_PER_ITEM = 5
  # The most files a ranked search reads, however many a skill folds into one.
  MAX_FETCH = 1_000
  SNIPPET_RADIUS = 120

  # What a search narrows to, as a person or a model picks one.
  KINDS = %w[note prompt skill attachment].freeze

  # A file, or with `skill` the skill it is found as: then `content_item` is
  # its best-matching file (SKILL.md for a skill listed by name, when the
  # caller reaches it, or nil).
  Result = Struct.new(:content_item, :matches, :skill) do
    def skill? = !skill.nil?
  end
  Match = Struct.new(:line_number, :text, :field, :file)

  # @param library [Library] the library to search
  # @param query [String] what to find: words, ranked (or a literal string,
  #   with exact: true, LIKE wildcards escaped); may be blank with a filter
  # @param folder [Folder, nil] restrict to this folder's subtree
  # @param kinds [Array<String>, nil] restrict to these of KINDS
  # @param items [ActiveRecord::Relation, nil] the content items the searcher
  #   may look at; nil is the whole library. A custom member's search passes
  #   ReachableLibraries#content_items so nothing outside a grant can match.
  # @param folders [ActiveRecord::Relation, nil] the folders the caller
  #   reaches, which decide the skills a file is found as; nil is all of them.
  #   Passed with `items` (ReachableLibraries#folders).
  # @param exact [Boolean] the literal substring scan instead of the ranking
  # @param frontmatter [Hash, nil] key => value pairs every result carries
  def initialize(library:, query:, folder: nil, kinds: nil, limit: MAX_RESULTS, items: nil, folders: nil, exact: false, frontmatter: nil)
    @library = library
    @items = items
    @folders = folders
    @query = query.to_s
    @folder = folder
    @kinds = Array(kinds).presence
    @limit = limit.to_i.clamp(1, MAX_RESULTS)
    @exact = exact
    @frontmatter = self.class.filters(frontmatter)
  end

  # `frontmatter` as {key => value} strings, or ArgumentError for a value a
  # filter cannot compare.
  def self.filters(frontmatter)
    return {} if frontmatter.blank?
    raise ArgumentError, "frontmatter is an object of key: value pairs" unless frontmatter.respond_to?(:to_h)

    frontmatter.to_h.to_h do |key, value|
      unless value.is_a?(String) || value.is_a?(Numeric) || value == true || value == false
        raise ArgumentError, "frontmatter #{key.to_s.inspect} must be a string, a number or true/false"
      end
      raise ArgumentError, "a frontmatter key is blank" if key.to_s.strip.empty?

      [key.to_s, value.to_s]
    end
  end

  def call
    return [] if @query.blank? && @frontmatter.empty? && @kinds.nil?
    return filtered if @query.blank?
    return roll_up(literal) if @exact

    ranked = ranked_results
    # A query using the ranking's own syntax ("a phrase", -word, or) means
    # what the ranking read it as: a file it left out is not put back by
    # the literal string. exact: true finds that string itself.
    return ranked if ranked.any? || operators?

    roll_up(literal)
  end

  private

  def operators? = @query.match?(/"|(?:\A|\s)-\S|\s+or\s+/i)

  # The files the caller may see and asked for, before any query.
  def scope
    scope = @library.content_items.active
    scope = scope.where(id: @items.select(:id)) if @items
    scope = by_kind(scope) if @kinds
    scope = scope.where(folder_id: subtree_folder_ids) if @folder
    scope = scope.where(id: filtered_documents.select(:content_item_id)) if @frontmatter.any?
    scope
  end

  # A file kind keeps the files of that kind outside every skill, and `skill`
  # every file inside one.
  def by_kind(scope)
    in_skills = scope.where(folder_id: skill_tree_folders.select(:id))
    file_kinds = @kinds - ["skill"]
    loose = scope.where(kind: file_kinds).where.not(folder_id: skill_tree_folders.select(:id))
      .or(scope.where(kind: file_kinds, folder_id: nil))
    return loose unless @kinds.include?("skill")
    return in_skills if file_kinds.empty?

    in_skills.or(loose)
  end

  # The library's skills the caller reaches.
  def skills
    skills = @library.folders.active.where(kind: "skill")
    @folders ? skills.where(id: @folders.select(:id)) : skills
  end

  # Every folder that is one of #skills or lies inside one. A skill cannot
  # hold a skill, so a folder is inside at most one.
  def skill_tree_folders
    @library.folders.where(<<~SQL.squish)
      EXISTS (SELECT 1 FROM (#{skills.select(:path).to_sql}) skills
        WHERE folders.path = skills.path OR starts_with(folders.path, skills.path || '/'))
    SQL
  end

  # #skills by path, to find the one a file is in.
  def skills_by_path
    @skills_by_path ||= skills.index_by(&:path)
  end

  # The skill a file is in, or nil: the folder's path or one of its parents'.
  def skill_of(item)
    return nil if skills_by_path.empty? || item.folder.nil?

    segments = item.folder.path.split("/")
    segments.size.downto(1).each do |count|
      skill = skills_by_path[segments.first(count).join("/")]
      return skill if skill
    end
    nil
  end

  # Each file inside a skill folded into the skill, which keeps the rank of
  # its best file and gathers every file's lines, labeled by file.
  def roll_up(results)
    rolled = {}
    results.each do |result|
      skill = skill_of(result.content_item)
      next rolled[result.content_item.id] ||= result unless skill

      file = result.content_item.path.delete_prefix("#{skill.path}/")
      matches = result.matches.map { |match| match.dup.tap { it.file = file } }
      if (found = rolled[skill.id])
        found.matches.concat(matches)
      else
        rolled[skill.id] = Result.new(content_item: result.content_item, matches: matches, skill: skill)
      end
    end
    rolled.values.each { it.matches = it.matches.first(MAX_MATCHES_PER_ITEM) }.first(@limit)
  end

  # The ranked files rolled up. A skill can fold many files into one result,
  # so more files are read until the results fill the limit or the matches
  # run out (MAX_FETCH at most).
  def ranked_results
    fetch = @limit
    loop do
      results, exhausted = ranked(fetch)
      rolled = roll_up(results)
      return rolled if rolled.size >= @limit || exhausted || skills_by_path.empty? || fetch >= MAX_FETCH

      fetch = [fetch * 4, MAX_FETCH].min
    end
  end

  # The documents carrying every filter's value: equal to a scalar, or one of
  # a list's items, case-insensitively.
  def filtered_documents
    @frontmatter.reduce(ContentSearchDocument.all) do |documents, (key, value)|
      documents.where(<<~SQL.squish, key: key, value: value)
        CASE jsonb_typeof(frontmatter -> :key)
          WHEN 'array' THEN EXISTS (
            SELECT 1 FROM jsonb_array_elements_text(frontmatter -> :key) AS element(value)
            WHERE lower(element.value) = lower(:value))
          WHEN 'object' THEN false
          ELSE lower(frontmatter ->> :key) = lower(:value)
        END
      SQL
    end
  end

  # A filter or a kind with nothing to find: every file that passes it, and
  # every skill holding one, by name.
  def filtered
    scope = self.scope
    in_skills = scope.where(folder_id: skill_tree_folders.select(:id))
    files = scope.where.not(id: in_skills.select(:id)).includes(:folder).order(:name, :id).limit(@limit)
      .map { Result.new(content_item: it, matches: []) }
    (files + listed_skills(in_skills)).sort_by { [(it.skill || it.content_item).name.downcase, it.skill ? 0 : 1] }.first(@limit)
  end

  # The skills holding a file of `items`, by name, each with its SKILL.md
  # when `items` holds it.
  def listed_skills(items)
    skills = self.skills.where(<<~SQL.squish).order(:name).limit(@limit).to_a
      EXISTS (SELECT 1 FROM content_items listed JOIN folders placed ON placed.id = listed.folder_id
        WHERE listed.id IN (#{items.select(:id).to_sql})
          AND (placed.path = folders.path OR starts_with(placed.path, folders.path || '/')))
    SQL
    manifests = items.where(folder_id: skills.map(&:id), name: "SKILL.md").includes(:folder).index_by(&:folder_id)
    skills.map { Result.new(content_item: manifests[it.id], matches: [], skill: it) }
  end

  # The best `fetch` files first, and whether there are no more. Ties go to
  # the name, so an answer reads the same twice.
  def ranked(fetch)
    query = ["websearch_to_tsquery(?::regconfig, ?)", ContentSearchDocument::CONFIG, @query]
    tsquery = ContentSearchDocument.sanitize_sql_array(query)
    rows = ContentSearchDocument
      .where(content_item_id: scope.select(:id))
      .where("search_vector @@ #{tsquery}")
      .order(Arel.sql("ts_rank_cd(search_vector, #{tsquery}) DESC"), :name, :content_item_id)
      .limit(fetch)
      .pluck(:content_item_id)
    return [[], true] if rows.empty?

    items = scope.where(id: rows).includes(:folder).index_by(&:id)
    lines = ranked_lines(items.keys)
    fields = ranked_fields(items.keys - lines.keys)
    results = rows.filter_map do |id|
      item = items[id] or next
      Result.new(content_item: item, matches: lines[id] || fields[id] || [])
    end
    [results, rows.size < fetch]
  end

  # The words of the query as the search reads them (its lexemes).
  def lexemes
    @lexemes ||= ContentSearchDocument.connection.select_values(ContentSearchDocument.sanitize_sql_array(
      ["SELECT unnest(tsvector_to_array(to_tsvector(?::regconfig, ?)))", ContentSearchDocument::CONFIG, @query]
    ))
  end

  # The lines of each document holding a word of the query, as the search
  # read it (the same stemming), so "linking" shows the line that says
  # "links". The first MAX_MATCHES_PER_ITEM per file, in line order.
  #
  # Analyzing a line is the expensive step, so only a line containing one of
  # #line_prefixes is analyzed, and each document's scan stops at its limit
  # (unnest yields lines in order, so there is no sort to wait on).
  def ranked_lines(item_ids)
    return {} if item_ids.empty? || lexemes.empty?

    sql = ContentSearchDocument.sanitize_sql_array([<<~SQL.squish, *hit_binds, line_prefixes, ContentSearchDocument::CONFIG, lexemes, item_ids, scope.select(:id)])
      SELECT documents.content_item_id, hits.number, #{HEADLINE}
      FROM content_search_documents documents
      CROSS JOIN LATERAL (
        SELECT numbered.number, numbered.line
        FROM unnest(string_to_array(documents.body, E'\\n')) WITH ORDINALITY AS numbered(line, number)
        WHERE numbered.line ILIKE ANY (ARRAY[?]::text[])
          AND tsvector_to_array(to_tsvector(?::regconfig, numbered.line)) && ARRAY[?]::text[]
        LIMIT #{MAX_MATCHES_PER_ITEM}
      ) hits
      CROSS JOIN LATERAL (SELECT hits.line AS content) searched
      WHERE documents.content_item_id IN (?)
        AND documents.content_item_id IN (?)
      ORDER BY documents.content_item_id, hits.number
    SQL
    ContentSearchDocument.connection.select_rows(sql).group_by(&:first).transform_values do |found|
      found.first(MAX_MATCHES_PER_ITEM).map do |(_, number, headline)|
        Match.new(line_number: number.to_i, text: excerpt_of(headline.chomp("\r")))
      end
    end
  end

  # LIKE patterns every line holding a word of the query contains: each
  # lexeme less its last letter, since stemming rewrites a word's ending
  # ("studies" and "study" are both "studi", and "study" holds "stud").
  def line_prefixes
    @line_prefixes ||= lexemes.map { |lexeme| "%#{sanitize_like((lexeme.length > 3) ? lexeme[0...-1] : lexeme)}%" }.uniq
  end

  # The frontmatter fields of each document holding a word of the query, for
  # a file that ranked with no line of its body holding one: `field: value`,
  # with no line number, as the frontmatter kept beside a body has none.
  def ranked_fields(item_ids)
    return {} if item_ids.empty? || lexemes.empty?

    sql = ContentSearchDocument.sanitize_sql_array([<<~SQL.squish, *hit_binds, item_ids, scope.select(:id), ContentSearchDocument::CONFIG, lexemes])
      SELECT documents.content_item_id, fields.key, #{HEADLINE}
      FROM content_search_documents documents
      CROSS JOIN LATERAL jsonb_each(documents.frontmatter) AS fields(key, value)
      CROSS JOIN LATERAL (SELECT #{FIELD_TEXT} AS content) searched
      WHERE documents.content_item_id IN (?)
        AND documents.content_item_id IN (?)
        AND tsvector_to_array(jsonb_to_tsvector(?::regconfig, fields.value, '["string", "numeric"]')) && ARRAY[?]::text[]
      ORDER BY documents.content_item_id, fields.key
    SQL
    ContentSearchDocument.connection.select_rows(sql).group_by(&:first).transform_values do |found|
      found.first(MAX_MATCHES_PER_ITEM).map do |(_, key, headline)|
        Match.new(line_number: nil, field: key, text: excerpt_of(headline))
      end
    end
  end

  # `searched.content` with every word the query's words match marked, as
  # the search reads it: PostgreSQL's own headline, with the same
  # configuration and the query's lexemes, so a word whose stem is not a
  # substring of it ("study" for "studies") is marked where it is.
  HEADLINE = <<~SQL.squish
    ts_headline(?::regconfig, searched.content,
      (SELECT string_agg('''' || replace(lexeme, '''', '''''') || '''', ' | ') FROM unnest(ARRAY[?]::text[]) AS lexeme)::tsquery,
      ?)
  SQL

  # A field's value as frontmatter would show it, so its words are marked
  # where the reader sees them: a string bare, a list comma-separated,
  # anything else as JSON.
  FIELD_TEXT = <<~SQL.squish
    CASE jsonb_typeof(fields.value)
      WHEN 'string' THEN fields.value #>> '{}'
      WHEN 'array' THEN (SELECT string_agg(CASE jsonb_typeof(element) WHEN 'string' THEN element #>> '{}' ELSE element::text END, ', ')
        FROM jsonb_array_elements(fields.value) AS element)
      ELSE fields.value::text
    END
  SQL

  def hit_binds = [ContentSearchDocument::CONFIG, lexemes, %(HighlightAll=true, StartSel="#{start_mark}", StopSel="#{stop_mark}")]

  # Marks around each word the query's words match, made for this search so
  # no text a file holds can be read as one.
  def marks = @marks ||= SecureRandom.hex(8).then { |token| ["[[start-#{token}]]", "[[stop-#{token}]]"] }
  def start_mark = marks.first
  def stop_mark = marks.last

  # A headline's text excerpted around its first marked word, the one the
  # search matched, at the place PostgreSQL marked it.
  def excerpt_of(headline)
    start = headline.index(start_mark)
    text = headline.gsub(start_mark, "").gsub(stop_mark, "")
    return excerpt(text, 0, 0) unless start

    stop = headline.index(stop_mark, start) || start + start_mark.length
    excerpt(text, start, stop - start - start_mark.length)
  end

  # The literal scan: the string anywhere in a body or a name.
  def literal
    items_by_id = candidate_items.index_by(&:id)
    return [] if items_by_id.empty?

    by_body = current_bodies(bodied_item_ids(items_by_id)).to_h
    items_by_id.filter_map do |item_id, item|
      matches = matches_in(by_body[item_id].to_s)
      next Result.new(content_item: item, matches: matches) if matches.any?
      next Result.new(content_item: item, matches: []) if name_matches?(item)

      nil
    end
  end

  # Everything the caller asked for, narrowed to what could possibly match:
  # either the name matches, or there is a body that might. Attachments reach
  # this list — they are excluded only from the BODY scan below, because
  # their payload is a storage pointer and matching it would mean matching a
  # key nobody wrote.
  def candidate_items
    scope = self.scope
    scope.where("name ILIKE :q", q: like_pattern)
      .or(scope.where.not(kind: "attachment"))
      .includes(:folder)
  end

  # Only these have something to grep.
  def bodied_item_ids(items_by_id)
    items_by_id.reject { |_, item| item.kind == "attachment" }.keys
  end

  def name_matches?(item)
    item.name.to_s.downcase.include?(@query.downcase)
  end

  def like_pattern = "%#{sanitize_like(@query)}%"

  # The subtree, by cached path prefix — the same projection a folder rename
  # rewrites, so it needs no recursive query. Items directly in the folder come
  # from its own id.
  def subtree_folder_ids
    descendants = @library.folders.active.where(
      "path = :path OR path LIKE :prefix",
      path: @folder.path, prefix: "#{sanitize_like(@folder.path)}/%"
    )
    descendants.pluck(:id)
  end

  # One row per item: its current version's body. DISTINCT ON is the cheap way
  # to say "highest version_number per item" without a correlated subquery, and
  # the (content_item_id, version_number) unique index already orders it.
  def current_bodies(item_ids)
    rows = ContentVersion
      .select("DISTINCT ON (content_item_id) content_item_id, payload ->> 'body' AS body")
      .where(content_item_id: item_ids)
      .where(content_item_id: scope.select(:id))
      .order("content_item_id, version_number DESC")

    ContentVersion
      .from(rows, :versions)
      .where("versions.body ILIKE ?", "%#{sanitize_like(@query)}%")
      .pluck(Arel.sql("versions.content_item_id"), Arel.sql("versions.body"))
  end

  # Grep-shaped output: the line the match is on, trimmed around it, so the
  # model sees where the string lives rather than being handed whole files.
  def matches_in(body)
    needle = @query.downcase
    body.to_s.each_line.with_index(1).filter_map { |line, number|
      index = line.downcase.index(needle)
      next unless index

      Match.new(line_number: number, text: excerpt(line.chomp, index, @query.length))
    }.first(MAX_MATCHES_PER_ITEM)
  end

  def excerpt(line, index, length)
    return line if line.length <= SNIPPET_RADIUS * 2

    from = [index - SNIPPET_RADIUS, 0].max
    to = [index + length + SNIPPET_RADIUS, line.length].min
    "#{"…" if from > 0}#{line[from...to]}#{"…" if to < line.length}"
  end

  # LIKE metacharacters in a user string are literal text, not pattern syntax.
  def sanitize_like(value) = ActiveRecord::Base.sanitize_sql_like(value.to_s)
end
