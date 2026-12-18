# frozen_string_literal: true

# Parse and render YAML frontmatter for content items (prompts and notes).
#
# On ingress (PUT): parse() splits a raw body into user_frontmatter (a Hash)
# and the stripped body text. Both are stored in the ContentVersion payload so
# the frontmatter round-trips back to the client on GET.
#
# On egress (GET): render() prepends the stored user_frontmatter (if non-empty)
# back onto the body.
# No synthetic keys (e.g. updated_at) are ever injected.
#
# Skills do not use this module — their frontmatter lives inside SKILL.md in the
# folder tree and is composed exclusively by SkillMd.build (via SkillManager).
class ContentItem
  module Frontmatter
    # Matches the opening --- through the closing --- (at the end of the file,
    # or followed by a newline), then consumes any immediately following blank
    # lines so the stored body has no leading space. Lines may end in CRLF, as
    # a file saved on Windows does.
    FRONTMATTER_RE = /\A---[ \t]*\r?\n(.*?)\r?\n---[ \t]*(?:\r?\n|\z)(?:[ \t]*\r?\n)*/m

    # Scalars YAML reads as objects: an unquoted date is common in frontmatter.
    PERMITTED_CLASSES = [Date, Time, Symbol].freeze

    module_function

    # Split raw_body into { user_frontmatter: Hash, body: String }.
    # If no frontmatter block is found, user_frontmatter is {} and body is unchanged.
    def parse(raw_body)
      raw_body = raw_body.to_s
      return {user_frontmatter: {}, body: raw_body} if raw_body.empty?

      match = raw_body.match(FRONTMATTER_RE)
      return {user_frontmatter: {}, body: raw_body} unless match

      inner = match[1].delete("\r")
      parsed = begin
        YAML.safe_load(inner, permitted_classes: PERMITTED_CLASSES)
      rescue Psych::Exception => e
        Rails.logger.warn("ContentItem::Frontmatter: unparseable frontmatter (#{inner.bytesize} bytes): #{e.class}: #{e.message}")
        nil
      end
      # A block that is not a YAML mapping is kept as body text, so nothing the
      # author wrote is lost: it just is not frontmatter.
      return {user_frontmatter: {}, body: raw_body} unless parsed.is_a?(Hash)

      {user_frontmatter: parsed.transform_keys(&:to_s), body: raw_body[match[0].length..]}
    end

    # Reconstruct the file body from stored user_frontmatter and body text.
    # Returns body unchanged when there is nothing to emit — no --- block at all.
    # Uses a single \n between closing --- and body (no extra blank line).
    #
    # A `license:` key is user frontmatter like any other: an item has no license
    # of its own (it inherits its folder's), so nothing is added here.
    def render(user_frontmatter:, body:)
      fm = user_frontmatter || {}
      return body if fm.empty?
      yaml = fm.to_yaml  # already starts with "---\n"
      "#{yaml}---\n#{body}"
    end
  end
end
