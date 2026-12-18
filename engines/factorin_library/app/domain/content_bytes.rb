# frozen_string_literal: true

# The bytes a content item projects as a file — the one place that knows how a
# stored payload becomes the note a client downloads.
#
# Whatever serves or exports the file renders its body from here, and a host
# that stores a version's size asks #byte_size, so a length it reports always
# matches the body served; a file client treats a mismatch as corruption.
# Parameterized by payload rather than reading current_version, so a write can
# size a version before it is the current one.
module ContentBytes
  module_function

  # kind is the ContentItem kind ("note", "prompt", "attachment"). Notes and
  # prompts render from their payload; an attachment's payload is a pointer, so
  # its bytes come back from storage.
  def render(kind:, payload:)
    payload = payload.presence || {}
    return attachment_bytes(payload) if kind.to_s == "attachment"

    ContentItem::Frontmatter.render(
      user_frontmatter: payload.fetch("user_frontmatter", {}),
      body: payload["body"].to_s
    )
  end

  # Sizing an attachment must NOT go to storage — this runs on every write and every
  # listing, and the pointer already records the size storage confirmed at
  # upload. This is the one kind where byte_size is cheaper than render.
  def byte_size(kind:, payload:)
    if kind.to_s == "attachment"
      return (payload.presence || {}).dig("file", "byte_size").to_i
    end
    render(kind: kind, payload: payload).bytesize
  end

  # An attachment's bytes are wherever its pointer says they are. Small text
  # never reaches storage at all (AttachmentManager.inline_threshold_size), and
  # an inline pointer carries no key — reading only the key would serve every
  # .py and .json in the library as an empty file while byte_size below reports
  # its real length, which is the exact mismatch this module exists to prevent.
  def attachment_bytes(payload)
    file = payload["file"] || {}
    return file["content"].to_s if file["provider"] == "inline"

    key = file["key"]
    return "".b if key.blank?
    FactorinLibrary.storage.get(key: key)
  end
end
