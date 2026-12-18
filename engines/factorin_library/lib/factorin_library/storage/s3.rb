# frozen_string_literal: true

module FactorinLibrary
  module Storage
    # Bytes kept in a bucket of any store that speaks the S3 API: AWS, R2,
    # MinIO, Backblaze and the rest. `endpoint` names a store that is not
    # AWS, and `force_path_style` is for one that addresses a bucket by path
    # rather than by host name, as MinIO does by default. Credentials come
    # from the standard AWS environment (AWS_ACCESS_KEY_ID and
    # AWS_SECRET_ACCESS_KEY, a profile, or an instance role).
    #
    # The aws-sdk-s3 gem is loaded only when this adapter is built, so a host
    # that keeps its bytes on disk need not bundle it.
    #
    # Uploads of more than a part are streamed in parts (#put). Downloads and
    # uploads can skip the host entirely through a
    # presigned URL.
    class S3 < Base
      # 8 MB: small enough that a dropped part is a quick retry, large enough
      # that per-part overhead is amortized. Every part but the last must be
      # at least 5 MB, so this cannot go much lower.
      PART_SIZE = 8 * 1024 * 1024

      attr_reader :bucket

      def initialize(bucket:, region: "us-east-1", endpoint: nil, force_path_style: false, client: nil)
        super()
        begin
          require "aws-sdk-s3"
        rescue LoadError
          raise LoadError, "FactorinLibrary::Storage::S3 needs the aws-sdk-s3 gem: add it to the Gemfile, " \
            "or set FACTORIN_STORAGE=disk"
        end
        raise ArgumentError, "an S3 store needs a bucket" if bucket.to_s.empty?

        @bucket = bucket
        @client = client
        @client_options = {region: region, endpoint: endpoint, force_path_style: force_path_style || nil}.compact
      end

      def provider = "s3"

      def client
        @client ||= Aws::S3::Client.new(**@client_options)
      end

      # A body of one part or less is one PutObject: a multipart upload's
      # three round trips buy no resilience below a part. Anything longer is
      # streamed in parts, so it passes through a bounded buffer and a dropped
      # connection retries one part rather than the whole file.
      def put(key:, io:, content_type:, max_bytes: nil)
        first = read_part(io, max_bytes, 0)
        second = read_part(io, max_bytes, first.bytesize)
        return put_whole(key, first, content_type) if second.empty?

        put_in_parts(key, [first, second], io, content_type, max_bytes)
      rescue Aws::Errors::ServiceError => e
        raise UploadError, "Upload of #{key} failed: #{e.message}"
      end

      # Binary on every path: the SDK tags what it reads as UTF-8, and an image
      # tagged UTF-8 raises at the first string operation that looks inside it.
      # A store that cannot be reached is a DownloadError like one that
      # answers with an error: the SDK raises the first outside its service
      # errors once its retries are spent, and a caller rescues one class.
      # So is a body that does not match the checksum the store sent with it.
      def get(key:)
        client.get_object(bucket: bucket, key: key).body.read.force_encoding(Encoding::BINARY)
      rescue Aws::S3::Errors::NoSuchKey, Aws::S3::Errors::NotFound
        raise DownloadError, "Nothing stored at #{key}"
      rescue Aws::Errors::ServiceError, Aws::Errors::ChecksumError, Seahorse::Client::NetworkingError => e
        raise DownloadError, "Failed to download #{key}: #{e.message}"
      end

      def stream(key:, &block)
        client.get_object(bucket: bucket, key: key) { |chunk| block.call(chunk.b) }
        nil
      rescue Aws::S3::Errors::NoSuchKey, Aws::S3::Errors::NotFound
        raise DownloadError, "Nothing stored at #{key}"
      rescue Aws::Errors::ServiceError, Aws::Errors::ChecksumError, Seahorse::Client::NetworkingError => e
        raise DownloadError, "Failed to download #{key}: #{e.message}"
      end

      # Server-side: no bytes pass through the host. A copy carries its source's
      # metadata unless a content type replaces it.
      def copy(src_key:, dest_key:, content_type: nil, source_etag: nil)
        options = {bucket: bucket, copy_source: "#{bucket}/#{src_key}", key: dest_key}
        options.merge!(content_type: content_type, metadata_directive: "REPLACE") if content_type
        options[:copy_source_if_match] = source_etag if source_etag
        client.copy_object(**options)
        nil
      rescue Aws::S3::Errors::PreconditionFailed
        raise UploadError, "#{src_key} changed while it was being copied"
      rescue Aws::Errors::ServiceError => e
        raise UploadError, "Failed to copy #{src_key} to #{dest_key}: #{e.message}"
      end

      # Best effort: a failed delete leaves an orphan, which costs storage, and
      # is logged rather than raised into the write that asked for it.
      def delete(key:)
        client.delete_object(bucket: bucket, key: key)
        nil
      rescue Aws::Errors::ServiceError => e
        warn_about("delete of #{key} failed: #{e.message}")
        nil
      end

      def head(key:)
        object = client.head_object(bucket: bucket, key: key)
        {byte_size: object.content_length, etag: object.etag}
      rescue Aws::S3::Errors::NotFound, Aws::S3::Errors::NoSuchKey
        nil
      end

      # The object's own Content-Type, recorded when it was put, is what a
      # bucket serves, so `content_type` is not asked.
      def download_url(key:, expires_in: 60, disposition: nil, content_type: nil)
        options = {bucket: bucket, key: key, expires_in: expires_in}
        options[:response_content_disposition] = disposition if disposition
        presigner.presigned_url(:get_object, **options)
      end

      def uploads? = true

      def upload_url(key:, expires_in: 3600)
        presigner.presigned_url(:put_object, bucket: bucket, key: key, expires_in: expires_in)
      end

      private

      def presigner = Aws::S3::Presigner.new(client: client)

      # The next part of `io`, empty at its end, refusing a body past
      # max_bytes before any of it is sent.
      def read_part(io, max_bytes, sent)
        chunk = io.read(PART_SIZE).to_s.b
        raise BodyTooLarge if max_bytes && sent + chunk.bytesize > max_bytes

        chunk
      end

      def put_whole(key, body, content_type)
        client.put_object(bucket: bucket, key: key, body: body, content_type: content_type)
        Digest::SHA256.hexdigest(body)
      end

      def put_in_parts(key, read_ahead, io, content_type, max_bytes)
        upload_id = client.create_multipart_upload(bucket: bucket, key: key, content_type: content_type).upload_id
        parts = []
        total = 0
        digest = Digest::SHA256.new

        begin
          loop do
            chunk = read_ahead.shift || io.read(PART_SIZE).to_s.b
            break if chunk.empty?
            total += chunk.bytesize
            # The rescue below aborts the upload before this propagates.
            raise BodyTooLarge if max_bytes && total > max_bytes
            digest.update(chunk)
            part_number = parts.size + 1
            part = client.upload_part(
              bucket: bucket, key: key, upload_id: upload_id, part_number: part_number, body: chunk
            )
            parts << {etag: part.etag, part_number: part_number}
          end

          client.complete_multipart_upload(
            bucket: bucket, key: key, upload_id: upload_id, multipart_upload: {parts: parts}
          )
        rescue => e
          abort_upload(key, upload_id)
          raise if e.is_a?(BodyTooLarge)
          raise UploadError, "Upload of #{key} failed: #{e.message}"
        end

        digest.hexdigest
      end

      def abort_upload(key, upload_id)
        client.abort_multipart_upload(bucket: bucket, key: key, upload_id: upload_id)
      rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError => e
        warn_about("abort of the upload to #{key} failed: #{e.message}")
      end

      def warn_about(message)
        logger = (defined?(Rails) && Rails.respond_to?(:logger)) ? Rails.logger : nil
        logger ? logger.warn("FactorinLibrary::Storage::S3: #{message}") : Kernel.warn(message)
      end
    end
  end
end
