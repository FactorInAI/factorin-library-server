# An attachment's payload says where its bytes are. Usually that is a pointer
# into storage (FactorinLibrary::Storage): the version row records where the
# file landed and what it was, the object is immutable for the life of that
# version, and re-uploading writes a new key and a new version so history
# stays retrievable.
#
# Small *text* files are the exception, and they are the common case, since
# every non-markdown file in the library is an attachment. A 1 KB analyze.py has
# no business being a stored object — it would cost a round trip on every read
# and every skill materialization — so it is stored in the payload as a UTF-8
# string, exactly as a note's body is. That keeps diffs, version history and
# the editor working on source files, which is the whole point of a .py being
# an attachment rather than a note.
class AttachmentSchemaV1
  VERSION = "1.0"

  # Every file record carries these, whichever store it names. `key` is not
  # among them — an inline file has no key, because there is nowhere else to
  # look for it.
  REQUIRED_FILE_KEYS = %w[provider content_type byte_size etag].freeze

  # `bucket` is not among them: it only means something for s3, and a disk
  # has nothing to put there. The provider already says which store this is,
  # so recording an empty bucket beside it would be a second, weaker way of
  # saying the same thing.
  #
  # "inline" is the third: the bytes are in `content`, and there is no key.
  PROVIDERS = %w[s3 local inline].freeze

  # Text at or under this size lives in the payload
  # (FactorinLibrary.config.attachment_inline_bytes).
  def self.inline_threshold_size = FactorinLibrary.config.attachment_inline_bytes

  def self.validate!(payload)
    raise ArgumentError, "Payload must be a Hash" unless payload.is_a?(Hash)

    file = payload["file"]
    raise ArgumentError, "Attachment payload requires a 'file' Hash" unless file.is_a?(Hash)

    missing = REQUIRED_FILE_KEYS - file.keys
    raise ArgumentError, "Attachment file is missing #{missing.join(", ")}" if missing.any?

    provider = file["provider"]
    unless PROVIDERS.include?(provider)
      raise ArgumentError, "Invalid file.provider: #{provider}. Must be #{PROVIDERS.join(" or ")}"
    end
    if provider == "s3" && file["bucket"].blank?
      raise ArgumentError, "Missing file.bucket for s3 provider"
    end

    unless file["byte_size"].is_a?(Integer) && file["byte_size"] >= 0
      raise ArgumentError, "byte_size must be a non-negative Integer"
    end
    if provider == "inline"
      unless file["content"].is_a?(String)
        raise ArgumentError, "Inline attachment requires file.content as a String"
      end
    elsif !(file["key"].is_a?(String) && file["key"].present?)
      raise ArgumentError, "key must be a String"
    end

    true
  end
end
