# frozen_string_literal: true

# Renders a ContentItem into its filesystem-export form.
#
# For a markdown kind that is the payload body, preceded by YAML frontmatter
# when the item carries user frontmatter. Intentionally
# minimal and non-lossy: it prefers the raw body and adds nothing the item does
# not carry.
#
# For an attachment it is the bytes, and nothing else. An attachment's payload
# holds an AttachmentPointer into object storage and no body at all, so reading
# payload["body"] would give every attachment in an export an empty file. The
# bytes come back through the facade, which is the
# per-kind seam ContentKind names, and they are returned untouched: frontmatter,
# a trailing newline and a UTF-8 re-encode are all text conventions, and a PNG
# is not text.
#
# Returns bytes to write. The caller does not decide the encoding; this does.
class ContentItemRenderer
  def render(content_item)
    return binary_bytes(content_item) unless ContentKind[content_item.kind].body_in_payload?

    text(content_item).encode("UTF-8", invalid: :replace, undef: :replace)
  end

  private

  # ContentBytes is "the one place that knows how a stored payload becomes the
  # file a client downloads" — inline bytes where they are inline, a storage
  # download otherwise, and "" for a pointer with no key. Every download and
  # ContentVersion's sizing already read it; the exporter reads it too, so an
  # attachment cannot export as one thing and download as another.
  #
  # Returned untouched, in whatever encoding it arrives in.
  #
  # The TEXT path below deliberately does not delegate: ContentBytes puts one
  # newline after the closing "---" and appends nothing, this puts a blank line
  # and ends every file with a newline. They should almost certainly be the same
  # bytes, but making them so changes every exported markdown file, which is a
  # change of its own.
  def binary_bytes(content_item)
    ContentBytes.render(kind: content_item.kind, payload: content_item.current_payload).to_s
  end

  def text(content_item)
    payload = content_item.current_payload
    body = payload["body"].to_s

    frontmatter = payload["user_frontmatter"].is_a?(Hash) ? payload["user_frontmatter"].dup : {}

    out = +""
    out << frontmatter.to_yaml << "---\n\n" if frontmatter.present?
    out << body
    out << "\n" unless out.end_with?("\n")
    out
  end
end
