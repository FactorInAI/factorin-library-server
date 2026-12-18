# frozen_string_literal: true

# Where an attachment's bytes landed, in the shape a version payload records,
# written by a fresh upload (AttachmentManager) and by a copy into another
# library.
#
# The provider and the bucket are the storage adapter's
# (FactorinLibrary::Storage). `bucket` is an s3 fact: a disk has nothing to
# name, and writing "" there leaves a pointer that looks addressed and is not.
# This is the same rule AttachmentSchemaV1 validates.
#
#   AttachmentPointer.describe(key: k, content_type: "image/png", byte_size: 12, etag: e)
#   # => {"provider" => "s3",    "bucket" => "…", "key" => k, …}
#   # => {"provider" => "local",                  "key" => k, …}
class AttachmentPointer
  class << self
    def describe(key:, content_type:, byte_size:, etag:)
      pointer = {
        "provider" => provider,
        "key" => key,
        "content_type" => content_type,
        "byte_size" => byte_size.to_i,
        "etag" => etag
      }
      pointer["bucket"] = storage.bucket if storage.bucket.present?
      pointer
    end

    # Re-point an existing pointer at a key in this host's own storage, keeping
    # the parts that describe the file itself. Used by the copy path, where the
    # bytes have just been duplicated into a key the destination owns: the
    # origin's bucket must not survive into a pointer that no longer uses it.
    def repoint(pointer, key:)
      describe(
        key: key,
        content_type: pointer["content_type"],
        byte_size: pointer["byte_size"],
        etag: pointer["etag"]
      )
    end

    # A small text file, kept in the payload rather than sent to storage. The
    # etag is a content hash so callers that compare etags keep working across
    # both kinds of record.
    def describe_inline(content:, content_type:)
      {
        "provider" => "inline",
        "content" => content,
        "content_type" => content_type,
        "byte_size" => content.bytesize,
        "etag" => Digest::SHA256.hexdigest(content)
      }
    end

    def provider = storage.provider

    private

    def storage = FactorinLibrary.storage
  end
end
