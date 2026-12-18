# frozen_string_literal: true

# Builds a unified diff string (suitable for diff2html) representing the change
# between two ContentVersion payloads.
#
# Scoped to prompt, skill, note and attachment content items.
#
# A note or a prompt diffs as the file it is served as: its frontmatter, then
# its body (ContentBytes.render).
#
# For version 1 (no previous version), returns an all-additions diff so that
# diff2html has something meaningful to render on first-version views.
#
# An attachment diffs its actual bytes only when both versions are textual, no
# larger than textual_diff_max_bytes and free of NUL bytes; otherwise it diffs
# content_type/byte_size as text — a metadata diff rendered through the same UnifiedDiff, so
# diff2html and version rows work unchanged for a binary file.
#
# Usage:
#   ContentVersionDiffBuilder.call(previous_version: prev, current_version: curr)
class ContentVersionDiffBuilder
  DIFFABLE_KINDS = %w[prompt skill note attachment].freeze

  # Above this, a textual attachment diffs as metadata instead of content — a
  # 500 MB pull into an LCS diff is not acceptable on an async job
  # (FactorinLibrary.config.text_diff_max_bytes).
  def self.textual_diff_max_bytes = FactorinLibrary.config.text_diff_max_bytes

  # Whether an attachment's version, by its pointer, diffs as its text
  # rather than as its type and size (#attachment_diff): a textual type
  # within the size a diff reads. Only a text diff counts lines.
  def self.diffs_as_text?(pointer)
    pointer.present? && AttachmentManager.textual_content_type?(pointer["content_type"]) &&
      pointer["byte_size"].to_i <= textual_diff_max_bytes
  end

  # path: where the file is shown, when that is not where it stands now (a
  # restore's preview, which can bring a file back under another name).
  def self.call(previous_version:, current_version:, path: nil)
    new(previous_version: previous_version, current_version: current_version, path: path).call
  end

  # The diff of a file going away: everything `version` holds, removed. What
  # a version 1 diff is the other way round, for a file a change archives.
  def self.removal(version, path: nil) = new(previous_version: version, current_version: nil, path: path).removal

  def initialize(previous_version:, current_version:, path: nil)
    @prev = previous_version
    @curr = current_version
    @path = path
  end

  def call
    return nil unless DIFFABLE_KINDS.include?(@curr.content_item.kind)

    path = @path || @curr.content_item.path
    return attachment_diff(path) if @curr.content_item.kind == "attachment"

    files_before = extract_files(@prev&.payload, @curr.content_item.kind, path)
    files_after = extract_files(@curr.payload, @curr.content_item.kind, path)

    all_paths = (files_before.keys | files_after.keys).sort
    return nil if all_paths.empty?

    chunks = all_paths.filter_map do |path|
      before_text = files_before[path] || ""
      after_text = files_after[path] || ""
      next if before_text == after_text

      UnifiedDiff.generate(path, before_text, after_text)
    end

    chunks.empty? ? nil : chunks.join("\n")
  end

  def removal
    item = @prev.content_item
    return nil unless DIFFABLE_KINDS.include?(item.kind)

    path = @path || item.path
    files = (item.kind == "attachment") ? {path.to_s => removed_attachment_text} : extract_files(@prev.payload, item.kind, path)
    chunks = files.sort.filter_map { |path, text| UnifiedDiff.generate(path, text, "") unless text.empty? }
    chunks.empty? ? nil : chunks.join("\n")
  end

  private

  # An attachment's text when it diffs as text, else its metadata, as
  # #attachment_diff decides for one side.
  def removed_attachment_text
    pointer = @prev.payload["file"]
    text = attachment_text(pointer) if pointer && attachment_diffable_as_text?(pointer)
    return text unless text.nil? || text.include?("\0")

    attachment_lines_to_text(attachment_metadata_lines(pointer))
  end

  def attachment_diff(path)
    prev_pointer = @prev&.payload&.dig("file")
    curr_pointer = @curr.payload["file"] || {}

    if attachment_diffable_as_text?(prev_pointer) && attachment_diffable_as_text?(curr_pointer)
      before_text = attachment_text(prev_pointer)
      after_text = attachment_text(curr_pointer)
    end

    # The type is only the uploader's word, and application/octet-stream counts
    # as text, so the bytes get the last word: a NUL means binary, as it does
    # to git. It could not be stored either, since a text column refuses NUL.
    if before_text.nil? || after_text.nil? || before_text.include?("\0") || after_text.include?("\0")
      before_text, after_text = attachment_metadata_texts(prev_pointer, curr_pointer)
    end

    return nil if before_text == after_text
    UnifiedDiff.generate(path, before_text, after_text)
  end

  # nil (version 1's "before") is vacuously text-diffable — there is nothing on
  # that side to disqualify it, so the decision falls entirely to the other
  # version, exactly like every other kind's version-1 all-additions diff.
  def attachment_diffable_as_text?(pointer)
    pointer.nil? || self.class.diffs_as_text?(pointer)
  end

  def attachment_text(pointer)
    return "" if pointer.nil?
    return pointer["content"].to_s if pointer["provider"] == "inline"
    return "" if pointer["key"].blank?
    # Storage hands back binary; only a textual type gets here, so read it as
    # the UTF-8 an inline pointer already is, with any stray bytes replaced.
    FactorinLibrary.storage.get(key: pointer["key"]).to_s.dup.force_encoding(Encoding::UTF_8).scrub
  end

  # content_type/byte_size rendered as text, the same way a text file's body
  # would be. When neither changed but the version did (etag differs — new
  # bytes at the same size and type), a bare metadata diff would be empty and
  # hide a real version, so a one-line marker is appended instead of nil.
  def attachment_metadata_texts(prev_pointer, curr_pointer)
    before_lines = attachment_metadata_lines(prev_pointer)
    after_lines = attachment_metadata_lines(curr_pointer)

    if before_lines == after_lines && prev_pointer.present? && curr_pointer.present? &&
        prev_pointer["etag"] != curr_pointer["etag"]
      after_lines += ["content: replaced (same byte_size and content_type)"]
    end

    [attachment_lines_to_text(before_lines), attachment_lines_to_text(after_lines)]
  end

  def attachment_metadata_lines(pointer)
    return [] if pointer.blank?
    ["content_type: #{pointer["content_type"]}", "byte_size: #{pointer["byte_size"]}"]
  end

  def attachment_lines_to_text(lines)
    lines.empty? ? "" : "#{lines.join("\n")}\n"
  end

  def extract_files(payload, kind, path)
    return {} if payload.nil?

    case kind
    when "prompt", "note"
      # The file as it is served, frontmatter and all (ContentBytes): a save
      # that changes only the frontmatter (a requirement, an Added frontmatter
      # key) is a change to the file, and diffing the body alone would hide it.
      {path.to_s => ContentBytes.render(kind: kind, payload: payload)}
    when "skill"
      flatten_skill_tree(payload["tree"] || {}, "#{path}/")
    else
      {}
    end
  end

  def flatten_skill_tree(tree, prefix = "")
    tree.each_with_object({}) do |(key, value), result|
      if value.is_a?(Hash)
        result.merge!(flatten_skill_tree(value, "#{prefix}#{key}"))
      else
        result["#{prefix}#{key}"] = value.to_s
      end
    end
  end

  # Generates a standard unified diff string from two text strings.
  # Output format is compatible with diff2html (standard unified diff, not git-extended).
  module UnifiedDiff
    CONTEXT_LINES = 3

    def self.generate(filename, before_text, after_text)
      before_lines = before_text.lines
      after_lines = after_text.lines

      hunks = build_hunks(before_lines, after_lines)
      return nil if hunks.empty?

      is_new = before_text.empty?
      is_deleted = after_text.empty?

      if is_new
        git_header = "diff --git a/dev/null b/#{filename}\nnew file mode 100644\n"
        file_header = "--- /dev/null\n+++ b/#{filename}\n"
      elsif is_deleted
        git_header = "diff --git a/#{filename} b/dev/null\ndeleted file mode 100644\n"
        file_header = "--- a/#{filename}\n+++ /dev/null\n"
      else
        git_header = "diff --git a/#{filename} b/#{filename}\n"
        file_header = "--- a/#{filename}\n+++ b/#{filename}\n"
      end

      git_header + file_header + hunks.map { |h| format_hunk(h) }.join
    end

    # Returns an LCS table (lengths) for two arrays.
    def self.lcs_table(a, b)
      m = a.length
      n = b.length
      table = Array.new(m + 1) { Array.new(n + 1, 0) }
      (1..m).each do |i|
        (1..n).each do |j|
          table[i][j] = if a[i - 1] == b[j - 1]
            table[i - 1][j - 1] + 1
          else
            [table[i - 1][j], table[i][j - 1]].max
          end
        end
      end
      table
    end

    # The most cells an LCS table is given: its memory and its time both grow
    # with the product of the two line counts, which a payload's byte limit
    # does not bound (two 20,000-line files are 400 million cells).
    MAX_LCS_CELLS = 1_000_000

    # The edit script from one file's lines to the other's. Each element is
    # [:equal, line], [:delete, line], or [:insert, line].
    #
    # Two files small enough are compared whole. Larger ones are compared
    # between the lines they open and close with in common, which is where an
    # edit to a long file is; and where even that is too much to tabulate, the
    # part that differs is given as removed and then added, which is a true
    # diff though not the shortest one.
    def self.edit_script(before_lines, after_lines)
      return lcs_script(before_lines, after_lines) if before_lines.length * after_lines.length <= MAX_LCS_CELLS

      shorter = [before_lines.length, after_lines.length].min
      head = 0
      head += 1 while head < shorter && before_lines[head] == after_lines[head]
      tail = 0
      tail += 1 while tail < shorter - head && before_lines[-1 - tail] == after_lines[-1 - tail]

      removed = before_lines[head...(before_lines.length - tail)]
      added = after_lines[head...(after_lines.length - tail)]
      middle = if removed.length * added.length <= MAX_LCS_CELLS
        lcs_script(removed, added)
      else
        removed.map { [:delete, it] } + added.map { [:insert, it] }
      end

      before_lines.first(head).map { [:equal, it] } + middle +
        before_lines[(before_lines.length - tail)..].map { [:equal, it] }
    end

    # Backtracks through the LCS table to produce an edit script.
    def self.lcs_script(before_lines, after_lines)
      table = lcs_table(before_lines, after_lines)
      script = []
      i = before_lines.length
      j = after_lines.length

      while i > 0 || j > 0
        if i > 0 && j > 0 && before_lines[i - 1] == after_lines[j - 1]
          script.unshift([:equal, before_lines[i - 1]])
          i -= 1
          j -= 1
        elsif j > 0 && (i == 0 || table[i][j - 1] >= table[i - 1][j])
          script.unshift([:insert, after_lines[j - 1]])
          j -= 1
        else
          script.unshift([:delete, before_lines[i - 1]])
          i -= 1
        end
      end

      script
    end

    # Groups the edit script into hunks with surrounding context.
    def self.build_hunks(before_lines, after_lines)
      script = edit_script(before_lines, after_lines)

      # Assign before/after line numbers to each edit entry
      annotated = []
      before_ln = 1
      after_ln = 1

      script.each do |op, line|
        case op
        when :equal
          annotated << {op: :equal, line: line, before_ln: before_ln, after_ln: after_ln}
          before_ln += 1
          after_ln += 1
        when :delete
          annotated << {op: :delete, line: line, before_ln: before_ln, after_ln: nil}
          before_ln += 1
        when :insert
          annotated << {op: :insert, line: line, before_ln: nil, after_ln: after_ln}
          after_ln += 1
        end
      end

      # Find indices of changed lines
      changed_indices = annotated.each_index.select { |i| annotated[i][:op] != :equal }
      return [] if changed_indices.empty?

      # Build hunk ranges (with CONTEXT_LINES on each side), merging overlapping ranges
      ranges = changed_indices.map do |ci|
        [(ci - CONTEXT_LINES), (ci + CONTEXT_LINES)].then { |s, e| [s.clamp(0, annotated.length - 1), e.clamp(0, annotated.length - 1)] }
      end

      merged = ranges.each_with_object([]) do |(s, e), acc|
        if acc.empty? || s > acc.last[1] + 1
          acc << [s, e]
        else
          acc.last[1] = [acc.last[1], e].max
        end
      end

      merged.map { |s, e| annotated[s..e] }
    end

    def self.format_hunk(entries)
      before_count = entries.count { |e| e[:op] != :insert }
      after_count = entries.count { |e| e[:op] != :delete }

      before_start = before_count.zero? ? 0 : (entries.find { |e| e[:before_ln] }&.fetch(:before_ln) || 1)
      after_start = after_count.zero? ? 0 : (entries.find { |e| e[:after_ln] }&.fetch(:after_ln) || 1)

      header = "@@ -#{before_start},#{before_count} +#{after_start},#{after_count} @@\n"

      lines = entries.map do |e|
        prefix = case e[:op]
        when :equal then " "
        when :delete then "-"
        when :insert then "+"
        end
        line = e[:line].end_with?("\n") ? e[:line] : "#{e[:line]}\n"
        "#{prefix}#{line}"
      end

      header + lines.join
    end
  end
end
