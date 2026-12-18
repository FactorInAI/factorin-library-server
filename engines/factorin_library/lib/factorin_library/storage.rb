# frozen_string_literal: true

require "digest"
require "fileutils"

module FactorinLibrary
  # Where an attachment's bytes live: one interface, an adapter behind it, and
  # the key layout every adapter shares.
  #
  # The host's adapter is FactorinLibrary.config.storage, which by default is
  # built from the environment:
  #
  #   FACTORIN_STORAGE              disk (the default) or s3
  #   FACTORIN_STORAGE_ROOT         disk: the directory the bytes are kept in
  #   FACTORIN_DISK_TRANSFER_URL    disk: the absolute URL the host serves
  #                                 StorageTransfersController under, for
  #                                 uploads and downloads by URL; none if unset
  #                                 (FactorinLibrary.config.disk_transfer_url)
  #   FACTORIN_S3_BUCKET            s3: the bucket
  #   FACTORIN_S3_REGION            s3: its region (us-east-1 if unset)
  #   FACTORIN_S3_ENDPOINT          s3: any S3-compatible store's URL, for
  #                                 one that is not AWS
  #   FACTORIN_S3_FORCE_PATH_STYLE  s3: "true" for a store that addresses
  #                                 buckets by path rather than by host
  #
  # An S3 store's credentials come from the standard AWS environment.
  #
  # Every adapter answers the same calls (Storage::Base), so nothing that
  # reads or writes an attachment asks which one it has. The one difference a
  # caller sees is a URL: a store that can mint one hands back a time-limited
  # download or upload URL (a bucket's presigned, a disk's signed by the host
  # where it serves them), and one that cannot answers nil, so the caller
  # streams the bytes through itself instead.
  module Storage
    class Error < StandardError; end

    class UploadError < Error; end

    class DownloadError < Error; end

    # A streamed upload passed its max_bytes. Distinct from UploadError so a
    # caller can answer "too large" rather than "failed". Nothing is left
    # behind in the store when it is raised.
    class BodyTooLarge < Error; end

    # Wraps a stream whose leading bytes have already been read into `prefix`,
    # so (prefix + the rest of io) can be handed to #put as one IO. A caller
    # peeks at the head to decide what to do with a body without trusting its
    # declared length. Tracks the true total read.
    class PrefixedIO
      attr_reader :total_read

      def initialize(prefix, io)
        @prefix = prefix.dup.b
        @io = io
        @total_read = 0
      end

      def read(length = nil)
        if length.nil?
          rest = @io.read
          out = @prefix + (rest ? rest.b : "".b)
          @prefix = "".b
          @total_read += out.bytesize
          return out
        end

        if @prefix.empty?
          chunk = @io.read(length)
          @total_read += chunk.bytesize if chunk
          return chunk
        end

        if @prefix.bytesize >= length
          out = @prefix.byteslice(0, length)
          @prefix = @prefix.byteslice(length..) || "".b
        else
          more = @io.read(length - @prefix.bytesize)
          out = @prefix + (more ? more.b : "".b)
          @prefix = "".b
        end
        @total_read += out.bytesize
        out
      end
    end

    # What every adapter answers. A key is an opaque string the caller built
    # (Storage.attachment_key); an adapter never interprets it.
    class Base
      # What a pointer records as the store its bytes are in: "local" for a
      # disk, "s3" for an S3-compatible bucket (AttachmentSchemaV1::PROVIDERS).
      def provider = raise(NotImplementedError)

      # The bucket a pointer records beside the provider, or nil for a store
      # that has none.
      def bucket = nil

      # Write the stream at `key`, reading it to its end. Raises BodyTooLarge,
      # leaving nothing at the key, when more than max_bytes arrive, and
      # UploadError when the store refuses. Answers the SHA-256 of the bytes
      # written, as hex.
      def put(key:, io:, content_type:, max_bytes: nil) = raise(NotImplementedError)

      # The bytes at `key`, binary. Raises DownloadError when there are none.
      def get(key:) = raise(NotImplementedError)

      # The bytes at `key`, a chunk at a time, without holding them all.
      # Raises DownloadError when there are none.
      def stream(key:, &block) = raise(NotImplementedError)

      # Copy the object at src_key to dest_key within this store.
      #
      # `content_type`, when given, is recorded on the copy rather than the
      # source's: what an uploader sent is not always what the bytes are.
      # `source_etag`, when given, makes the copy conditional on the source
      # still being the object whose etag that is (#head), so a size checked
      # a moment ago is the size copied. A store with no etags copies
      # unconditionally. Raises UploadError on failure.
      def copy(src_key:, dest_key:, content_type: nil, source_etag: nil) = raise(NotImplementedError)

      # Remove the object at `key`. Absent is not an error.
      def delete(key:) = raise(NotImplementedError)

      # The object's size and etag, or nil when there is none. The etag is
      # the store's own: whatever tells this object from one written at the
      # same key since.
      def head(key:) = raise(NotImplementedError)

      def exists?(key:) = !head(key: key).nil?

      def size(key:) = head(key: key)&.fetch(:byte_size)

      # A time-limited URL the bytes can be fetched from directly, or nil when
      # the store cannot mint one. `disposition` is a Content-Disposition the
      # response should carry, for a download that saves rather than shows,
      # and `content_type` the type the bytes were recorded as, for a store
      # that keeps none of its own beside them.
      def download_url(key:, expires_in: 60, disposition: nil, content_type: nil) = nil

      # A time-limited URL the bytes can be PUT to directly, or nil.
      def upload_url(key:, expires_in: 3600) = nil

      # Whether #upload_url mints URLs at all, asked before there is a key
      # to mint one for: what decides whether a write is offered the upload
      # by URL beside the bytes inline.
      def uploads? = false

      # Remove what is left under `prefix` that is older than `older_than`
      # seconds: the objects a scratch prefix collects from uploads never
      # finished. A bucket's lifecycle rule does this for it, so by default
      # nothing is done here.
      def prune(prefix:, older_than:) = nil

      # Whether a pointer's bytes are in this store: false only when the
      # pointer names a bucket and this store has another. A pointer copied
      # in from elsewhere must not have its object deleted here.
      def holds?(pointer)
        named = pointer && pointer["bucket"]
        named.blank? || bucket.blank? || named == bucket
      end

      private

      # Read `io` to its end in chunks, raising BodyTooLarge past max_bytes.
      def each_chunk(io, max_bytes:, chunk_size: 1024 * 1024)
        total = 0
        loop do
          chunk = io.read(chunk_size)
          break if chunk.nil? || chunk.empty?
          total += chunk.bytesize
          raise BodyTooLarge if max_bytes && total > max_bytes
          yield chunk.b
        end
        total
      end
    end

    # The key an attachment version's bytes are kept at. Everything a library
    # owns sits under one prefix, so one copy of libraries/{library_id}/ moves
    # all of its files, and every version has a key of its own, so replacing a
    # file never overwrites the bytes an older version points at. The name is
    # not in the key, only its extension, so a rename never touches storage:
    #
    #   {prefix/}libraries/{library_id}/attachments/{item_id}/{version}{ext}
    #
    # The prefix is FactorinLibrary.config.storage_key_prefix, none by default.
    def self.attachment_key(library_id:, content_item_id:, version_number:, name:)
      ext = File.extname(name.to_s).downcase
      library_key(library_id, "attachments", content_item_id, "#{version_number}#{ext}")
    end

    def self.library_key(library_id, *segments)
      prefixed_key(["libraries", library_id, *segments].join("/"))
    end

    # A key under the host's prefix, when it sets one.
    def self.prefixed_key(key)
      prefix = FactorinLibrary.config.storage_key_prefix&.call.presence
      prefix ? "#{prefix}/#{key}" : key
    end

    # The adapter FACTORIN_STORAGE names, configured from the environment.
    def self.from_env(env = ENV)
      case env["FACTORIN_STORAGE"].presence || "disk"
      when "disk"
        Disk.new(root: env["FACTORIN_STORAGE_ROOT"].presence || Disk.default_root)
      when "s3"
        S3.new(
          bucket: env["FACTORIN_S3_BUCKET"].presence || raise(ArgumentError, "FACTORIN_S3_BUCKET is required when FACTORIN_STORAGE is s3"),
          region: env["FACTORIN_S3_REGION"].presence || "us-east-1",
          endpoint: env["FACTORIN_S3_ENDPOINT"].presence,
          force_path_style: env["FACTORIN_S3_FORCE_PATH_STYLE"].to_s.downcase == "true"
        )
      else
        raise ArgumentError, "FACTORIN_STORAGE must be disk or s3, not #{env["FACTORIN_STORAGE"].inspect}"
      end
    end
  end
end

require "factorin_library/storage/transfer"
require "factorin_library/storage/disk"
require "factorin_library/storage/s3"
