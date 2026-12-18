# frozen_string_literal: true

# The links a markdown body writes, where it writes them.
#
#   ContentLinkParser.links(body)
#   # => [#<Link reference="../Notes/plan.md" offset=12 style=:markdown>, ...]
#
# Three forms, as Obsidian and every markdown editor write them:
#
#   [text](target "title")   ![alt](target)   [text](<target with spaces>)
#   [text](Report(2026).md)  (a pair of parentheses in a target is its own)
#   [[target]]   [[target|alias]]   [[target#heading]]   ![[embed]]
#   [label]: target           (a reference-style definition)
#
# A link's `reference` is its target as written, without the angle brackets,
# the `#heading` or the `|alias` around it, and still encoded as written:
# ContentLinkResolver decodes it. `offset` is where that reference starts in
# the body, so a rewrite (LinkRewriter) replaces the path and nothing around
# it. Code is not prose: nothing inside a fenced block or an inline code span
# is a link. Neither is a URL, a mail address or a bare `#heading`: those
# name nothing in a library.
#
# A plain domain object: it reads a string and changes nothing.
module ContentLinkParser
  Link = Data.define(:reference, :offset, :style) do
    def length = reference.length

    def wikilink? = style == :wikilink

    # A bare name (`plan`, `plan.md`): one segment, resolved from the
    # source's folder and then by a unique name anywhere in the library.
    def bare? = !reference.include?("/")
  end

  FENCE = /\A[ \t]{0,3}(`{3,}|~{3,})/
  INLINE_CODE = /(`+)[^`\n].*?\1/
  WIKILINK = /!?\[\[([^\[\]\n|#]*)(#[^\[\]\n|]*)?(\|[^\[\]\n]*)?\]\]/
  MARKDOWN = /!?\[(?:[^\[\]\n]|\[[^\[\]\n]*\])*\]\([ \t]*(?:<([^<>\n]*)>|((?:[^\s()<>]|\([^\s()<>]*\))+))(?:[ \t]+(?:"[^"\n]*"|'[^'\n]*'|\([^)\n]*\)))?[ \t]*\)/
  DEFINITION = /^[ \t]{0,3}\[(?!\^)[^\[\]\n]+\]:[ \t]*(?:<([^<>\n]*)>|(\S+))/
  SCHEME = /\A[a-z][a-z0-9+.-]*:/i

  module_function

  # Every link in `body`, in the order they appear.
  def links(body)
    text = body.to_s
    masked = mask_code(text)
    found = []

    # One pass: each wikilink is found and blanked as it is read, so a
    # markdown link is never read inside one.
    masked = masked.gsub(WIKILINK) do |whole|
      add(found, Regexp.last_match, 1, :wikilink)
      " " * whole.length
    end
    masked.to_enum(:scan, MARKDOWN).each do
      match = Regexp.last_match
      add(found, match, match[1] ? 1 : 2, :markdown)
    end
    masked.to_enum(:scan, DEFINITION).each do
      match = Regexp.last_match
      add(found, match, match[1] ? 1 : 2, :markdown)
    end

    found.sort_by(&:offset)
  end

  # `body` with each link's reference replaced: `replacements` maps a Link to
  # the reference it becomes. Applied from the end so every offset still
  # holds.
  def rewrite(body, replacements)
    replacements.sort_by { |link, _| -link.offset }.each_with_object(body.to_s.dup) do |(link, reference), text|
      text[link.offset, link.length] = reference
    end
  end

  # A path portion of a reference (what follows `#` is a heading in the
  # target, and a markdown link's `#` is part of its URL), or nil for one that
  # names nothing in a library.
  def add(found, match, group, style)
    raw = match[group].to_s
    offset = match.begin(group)
    path = (style == :wikilink) ? raw : raw.split("#", 2).first.to_s
    path = path.strip if style == :wikilink
    return if path.empty? || path.start_with?("//") || path.match?(SCHEME)

    offset += raw.index(path) if style == :wikilink
    found << Link.new(reference: path, offset: offset, style: style)
  end

  # The body with every fenced block and inline code span turned to spaces,
  # so nothing in code is read as a link and every offset still matches.
  def mask_code(text)
    out = +""
    fence = nil
    text.each_line do |line|
      if fence
        out << line.gsub(/[^\n]/, " ")
        fence = nil if line.match?(/\A[ \t]{0,3}#{Regexp.escape(fence)}/)
      elsif (open = line[FENCE, 1])
        fence = open
        out << line.gsub(/[^\n]/, " ")
      else
        out << line.gsub(INLINE_CODE) { |code| " " * code.length }
      end
    end
    out
  end
end
