# frozen_string_literal: true

module Attachments
  # An attachment's bytes, as factorin_read answers them. The facade's payload
  # is a *pointer* — a storage key, a size, a content type — so returning it the
  # way a note's payload is returned would hand a model asking for a PNG its
  # metadata and no picture.
  #
  # Images come back as images so the model can look at them, and a text file
  # (a .py, a .csv) as its text, which is what a model reading source wants.
  # Everything else comes back base64-encoded with its type named, which is the
  # most a text channel can do for a zip. Raises ArgumentError for what the
  # model can act on, which the calling tool turns into an error result.
  class Reader
    # The library's limit on bytes inside one tool call, in or out
    # (FactorinLibrary.config.mcp_inline_bytes): bytes cross this boundary
    # base64-encoded inside a JSON-RPC message, so the ceiling is about what
    # belongs in a tool call, not about what belongs in a library.
    def self.max_bytes = FactorinLibrary.config.mcp_inline_bytes

    IMAGE_TYPES = %w[image/png image/jpeg image/gif image/webp].freeze

    # Long enough for an agent to notice the URL and fetch it, short enough
    # that it is not a credential worth keeping.
    PRESIGNED_TTL = 300

    # A file that is neither an image nor text, over this, comes back to a
    # model as a download URL wherever the store hands one out, rather than as
    # base64 up to max_bytes. A model can carry on the order of 100 KB through
    # its context, so megabytes of base64 in a tool result are bytes it cannot
    # use; the write tool hands out an upload URL at any size for the same
    # reason. Where the store hands out no URL, base64 up to max_bytes is
    # still the only way out. A host's own API (.payload) is not a model and
    # keeps the base64.
    LINK_THRESHOLD = 100 * 1024

    # version: one of the item's versions to read, the current one when none
    # is named. described: what the caller adds to the file's description
    # (the version it is).
    def self.call(item, version: nil, described: {}) = new(item.to_facade(version: version), described: described).call

    # The same answer as plain data, for a caller that is not an MCP tool:
    # the file's description plus its text as content, its bytes as
    # content_base64, or a download_url over the cap. A host's own API may
    # serve attachments this way.
    def self.payload(item) = new(item.to_facade).payload

    def initialize(attachment, described: {})
      @attachment = attachment
      @described = described
    end

    attr_reader :attachment

    def call
      return picture(encoded) if !oversized? && IMAGE_TYPES.include?(attachment.content_type)

      json(payload(for_model: true))
    end

    def payload(for_model: false)
      # Over the cap the bytes leave by a different door rather than the read
      # failing. The limit is on this channel — base64 inside a JSON-RPC
      # message — not on the file, so a presigned URL carries what the
      # channel cannot.
      return described.merge(download_link) if oversized?
      return described.merge(content: text) if text

      link = offered_link if for_model && attachment.byte_size > LINK_THRESHOLD
      described.merge(link || {content_base64: encoded})
    end

    private

    def oversized? = attachment.byte_size > self.class.max_bytes

    def bytes
      @bytes ||= attachment.body.tap do |bytes|
        raise ArgumentError, "#{attachment.name} has no stored bytes." if bytes.blank?
      end
    end

    def encoded = Base64.strict_encode64(bytes)

    # The bytes as a string, when the type says text and the bytes agree.
    # AttachmentManager.textual_content_type? counts application/octet-stream
    # as text, so the bytes get the last word: valid UTF-8 with no NUL in it.
    def text
      return @text if defined?(@text)
      @text = if AttachmentManager.textual_content_type?(attachment.content_type)
        candidate = bytes.dup.force_encoding(Encoding::UTF_8)
        candidate if candidate.valid_encoding? && !candidate.include?("\0")
      end
    end

    def download_link
      offered_link or raise ArgumentError, "#{attachment.name} is #{attachment.byte_size} bytes, over the " \
        "#{self.class.max_bytes}-byte tool-call limit, and this library's storage hands out no download URL, " \
        "so it cannot be read through this tool."
    end

    # The bytes by URL, or nil where the store hands out none.
    def offered_link
      url = attachment.download_url(expires_in: PRESIGNED_TTL) or return nil
      {download_url: url, expires_in_seconds: PRESIGNED_TTL,
       note: "Too large to inline in a tool call. Fetch this URL to read the file."}
    end

    # The picture, and beside it what it is: an image block carries a type and
    # bytes and nothing else, so without the second block a model holding it
    # cannot say which file it is looking at, or pass its id on.
    def picture(encoded)
      MCP::Tool::Response.new(
        [{type: "image", data: encoded, mimeType: attachment.content_type}, {type: "text", text: described.to_json}],
        structured_content: described
      )
    end

    def described
      {kind: "attachment", id: attachment.id, name: attachment.name, path: attachment.path,
       **@described, content_type: attachment.content_type, byte_size: attachment.byte_size}
    end

    def json(hash) = MCP::Tool::Response.new([{type: "text", text: hash.to_json}], structured_content: hash)
  end
end
