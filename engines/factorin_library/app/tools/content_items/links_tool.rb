# frozen_string_literal: true

module ContentItems
  # What a file links to and what links to it: "what links here" and "what
  # does this lead to", one or two steps out, each link broken or not.
  #
  # Read from the link table (ContentLink), the projection of every body's
  # links, so it answers at once however large the library. Cut to what the
  # person reaches both ways: a file they cannot read is never a backlink,
  # and a link to one reads as broken, as factorin_read would find nothing at
  # its path.
  class LinksTool < FactorinLibrary.parent_tool
    MAX_LINKS = 50

    namespaced_tool_name "links"
    required_scope "content:read"
    title "List links in #{FactorinLibrary::Brand::NAME} library"
    description "List what a file in the user's #{FactorinLibrary::Brand::NAME} library links to and what links to it, " \
      "markdown links and wikilinks as written in each body. Each link out says what it resolves to, or that it is broken; " \
      "each link in names the file it is written in. With depth 2 it goes a step further each way: what the linked files " \
      "link to, and what links to the files linking here. Use it to answer \"what links here\" before changing or archiving a file, " \
      "and to follow a note to the notes it leads to. A skill has links in only. " \
      "Moving or renaming a file with factorin_move keeps the links to it true."
    annotations(read_only_hint: true, destructive_hint: false, idempotent_hint: true, open_world_hint: false)
    input_schema(
      properties: {
        id: {type: "string", description: "UUID of the file or skill, as factorin_read, factorin_list or factorin_search printed it"},
        depth: {type: "integer", minimum: 1, maximum: 2, description: "1 (default): its own links out and in. 2: one step further each way."},
        offset: {type: "integer", minimum: 0, description: "Skip this many links each way, for the next #{MAX_LINKS} when a list says there are more. Default 0."}
      },
      required: ["id"]
    )
    LINK = {
      type: "object",
      properties: {
        reference: {type: "string", description: "The link's target as the body writes it"},
        id: {type: "string"},
        kind: {type: "string"},
        path: {type: "string"},
        broken: {type: "boolean", description: "Out: the link resolves to nothing you can reach"},
        links_out: {type: "array", items: {type: "object"}},
        links_out_total: {type: "integer", description: "How many links out it has; call factorin_links on its id for the rest"},
        links_in: {type: "array", items: {type: "object"}},
        links_in_total: {type: "integer", description: "How many links in it has; call factorin_links on its id for the rest"}
      }
    }.freeze
    output_schema(
      properties: {
        id: {type: "string"},
        kind: {type: "string"},
        path: {type: "string"},
        offset: {type: "integer"},
        links_out: {type: "array", items: LINK},
        links_out_total: {type: "integer", description: "How many links out there are; more than listed means pass offset for the next"},
        links_in: {type: "array", items: LINK},
        links_in_total: {type: "integer", description: "How many links in there are; more than listed means pass offset for the next"}
      },
      required: %w[id kind path offset links_out links_out_total links_in links_in_total]
    )

    NONE = {links: [], total: 0}.freeze

    def self.call(id:, server_context:, depth: nil, offset: nil)
      authorize_read!(server_context)
      recover(server_context) do
        row = server_context.find_row!(id)
        server_context.audit.target = row
        server_context.library!(of: row)
        if row.is_a?(Folder) && !row.skill?
          raise ArgumentError, "#{row.path} is a folder, and a link names a file or a skill. factorin_list shows what is in it."
        end

        steps = depth.nil? ? 1 : Integer(depth.to_s, 10, exception: false)
        raise ArgumentError, "depth is 1 or 2" unless [1, 2].include?(steps)

        start = offset.nil? ? 0 : Integer(offset.to_s, 10, exception: false)
        raise ArgumentError, "offset is a whole number, 0 or more" if start.nil? || start.negative?

        out = row.is_a?(ContentItem) ? links_out(server_context, [row], steps, start).fetch(row.id, NONE) : NONE
        into = links_in(server_context, row.is_a?(Folder) ? {folder_ids: [row.id]} : {item_ids: [row.id]}, steps, start)
          .fetch(row.id, NONE)
        answer = {id: row.id, kind: kind_of(row), path: row.path, offset: start,
                  links_out: out[:links], links_out_total: out[:total], links_in: into[:links], links_in_total: into[:total]}
        json(answer, render(answer))
      end
    end

    class << self
      private

      # {source id => {links:, total:}} for each of `items`: a page of its
      # links out, by reference, and how many it has. Each step out is one
      # batch, whatever the number of files in it.
      def links_out(ctx, items, steps, start)
        return {} if items.empty?

        # The sources are cut to what the person reaches as the links are
        # read, at every step: a file moved out of reach since the step
        # before it is read as having no links.
        links = ContentLink.written_in(ctx.content_scope).where(source_id: items.map(&:id))
        totals = links.group(:source_id).count
        rows = page(links, by: "content_links.source_id", order: "content_links.reference, content_links.id", start: start)
          .includes(target_item: :folder, target_folder: []).to_a
        files = ctx.content_scope.where(id: rows.filter_map(&:target_item_id)).pluck(:id).to_set
        skills = ctx.folder_scope.where(id: rows.filter_map(&:target_folder_id)).pluck(:id).to_set
        target = ->(link) { (link.target_item if files.include?(link.target_item_id)) || (link.target_folder if skills.include?(link.target_folder_id)) }
        further = (steps > 1) ? links_out(ctx, rows.filter_map { target.call(it) }.grep(ContentItem).uniq(&:id), steps - 1, 0) : {}

        grouped = rows.group_by(&:source_id)
        items.to_h do |item|
          entries = grouped.fetch(item.id, []).map do |link|
            found = target.call(link)
            next {reference: link.reference, broken: true} unless found

            entry = {reference: link.reference, broken: false, id: found.id, kind: kind_of(found), path: found.path}
            if steps > 1 && found.is_a?(ContentItem)
              step = further.fetch(found.id, NONE)
              entry.merge!(links_out: step[:links], links_out_total: step[:total])
            end
            entry
          end
          [item.id, {links: entries, total: totals.fetch(item.id, 0)}]
        end
      end

      # {target id => {links:, total:}} for each file of `targets[:item_ids]`
      # and skill of `targets[:folder_ids]`: a page of the links to it from
      # files the person reaches, by the linking file's path, and how many
      # there are. One batch per step, as links_out. Each linking file's kind and path are
      # read in the statement that asks whether the person reaches it, so a
      # file moved out of reach meanwhile is never printed at its new path.
      def links_in(ctx, targets, steps, start)
        item_ids = targets.fetch(:item_ids, [])
        folder_ids = targets.fetch(:folder_ids, [])
        return {} if item_ids.empty? && folder_ids.empty?

        written = ContentLink.written_in(ctx.content_scope)
        links = written.where(target_item_id: item_ids).or(written.where(target_folder_id: folder_ids))
        key = "COALESCE(content_links.target_item_id, content_links.target_folder_id)"
        totals = links.group(Arel.sql(key)).count
        ordered = links
          .joins("JOIN content_items sources ON sources.id = content_links.source_id")
          .joins("LEFT JOIN folders source_folders ON source_folders.id = sources.folder_id")
        source_path = "concat_ws('/', source_folders.path, sources.name)"
        rows = page(ordered, by: key, start: start, order: "lower(#{source_path}), content_links.reference, content_links.id",
          extra: ["sources.kind AS source_kind", "#{source_path} AS source_path"]).to_a
        further = (steps > 1) ? links_in(ctx, {item_ids: rows.map(&:source_id).uniq}, steps - 1, 0) : {}

        grouped = rows.group_by { it.target_item_id || it.target_folder_id }
        (item_ids + folder_ids).to_h do |record_id|
          entries = grouped.fetch(record_id, []).map do |link|
            entry = {reference: link.reference, id: link.source_id, kind: link[:source_kind], path: link[:source_path]}
            if steps > 1
              step = further.fetch(link.source_id, NONE)
              entry.merge!(links_in: step[:links], links_in_total: step[:total])
            end
            entry
          end
          [record_id, {links: entries, total: totals.fetch(record_id, 0)}]
        end
      end

      # The links of `relation` numbered within each `by` in `order`, and the
      # MAX_LINKS of each after the first `start`.
      def page(relation, by:, order:, start:, extra: [])
        numbered = relation.select("content_links.*", *extra, "row_number() OVER (PARTITION BY #{by} ORDER BY #{order}) AS position")
        ContentLink.from(numbered, :content_links)
          .where("content_links.position > ? AND content_links.position <= ?", start, start + MAX_LINKS)
          .order("content_links.position")
      end

      def kind_of(row) = row.is_a?(Folder) ? "skill" : row.kind

      def render(answer)
        lines = ["#{answer[:path]}  (#{answer[:kind]} #{answer[:id]})"]
        if answer[:kind] != "skill"
          lines << heading("Links out", answer[:links_out].size, answer[:links_out_total], answer[:offset])
          lines.concat(out_lines(answer[:links_out], 1))
          lines << more(answer[:links_out].size, answer[:links_out_total], answer[:offset], 1)
        end
        lines << heading("Links in", answer[:links_in].size, answer[:links_in_total], answer[:offset])
        lines.concat(in_lines(answer[:links_in], 1))
        lines << more(answer[:links_in].size, answer[:links_in_total], answer[:offset], 1)
        lines.compact.join("\n")
      end

      def heading(label, shown, total, offset)
        return "#{label}: none" if total.zero?
        return "#{label} (#{total}):" if offset.zero? && shown == total
        return "#{label}: #{total}, none after offset #{offset}" if shown.zero?

        "#{label} (#{offset + 1} to #{offset + shown} of #{total}):"
      end

      # What a page leaves out, and how to get it: the next offset at the
      # top, another call on the file further down.
      def more(shown, total, offset, level, id: nil)
        left = total.to_i - offset - shown
        listed = id || level == 1
        return unless left.positive? && listed

        how = id ? "call factorin_links on #{id}" : "pass offset: #{offset + shown}"
        "#{"  " * level}... #{left} more: #{how}"
      end

      def out_lines(links, level)
        links.flat_map do |link|
          pad = "  " * level
          line = if link[:broken]
            "#{pad}-> broken: #{link[:reference].inspect} resolves to nothing"
          else
            "#{pad}-> #{link[:path]}  (#{link[:kind]} #{link[:id]}) as #{link[:reference].inspect}"
          end
          further = link[:links_out] || []
          [line, *out_lines(further, level + 1), more(further.size, link[:links_out_total], 0, level + 1, id: link[:id])].compact
        end
      end

      def in_lines(links, level)
        links.flat_map do |link|
          pad = "  " * level
          further = link[:links_in] || []
          ["#{pad}<- #{link[:path]}  (#{link[:kind]} #{link[:id]}) as #{link[:reference].inspect}",
            *in_lines(further, level + 1), more(further.size, link[:links_in_total], 0, level + 1, id: link[:id])].compact
        end
      end
    end
  end
end
