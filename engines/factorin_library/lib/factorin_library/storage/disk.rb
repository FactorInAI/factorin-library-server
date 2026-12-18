# frozen_string_literal: true

require "securerandom"

module FactorinLibrary
  module Storage
    # Bytes kept in a directory on this machine, each key a file under the
    # root. A write lands in a temporary file beside its destination and is
    # renamed into place, so a reader never sees half a file and a failed
    # write leaves nothing at the key.
    #
    # A disk mints URLs only where the host serves its transfers and says
    # where (Storage::Transfer, FactorinLibrary.config.disk_transfer_url): the
    # bytes then go up and come down through the host by a signed URL, as a
    # bucket's do by a presigned one. Elsewhere it mints none, and a download
    # streams through the host. Either way the root must persist across
    # restarts and deploys, or the library's files go with it.
    class Disk < Base
      attr_reader :root

      # Under the host's own storage directory unless FACTORIN_STORAGE_ROOT
      # says otherwise.
      def self.default_root = Rails.root.join("storage", "attachments").to_s

      def initialize(root:)
        super()
        @root = File.expand_path(root.to_s)
      end

      def provider = "local"

      def put(key:, io:, content_type: nil, max_bytes: nil)
        digest = Digest::SHA256.new
        write_atomically(path_for(key)) do |file|
          each_chunk(io, max_bytes: max_bytes) do |chunk|
            digest.update(chunk)
            file.write(chunk)
          end
        end
        digest.hexdigest
      rescue SystemCallError, IOError => e
        raise UploadError, "Failed to write #{key}: #{e.message}"
      end

      def get(key:)
        File.binread(path_for(key))
      rescue Errno::ENOENT, Errno::EISDIR
        raise DownloadError, "Nothing stored at #{key}"
      end

      def stream(key:)
        File.open(path_for(key), "rb") do |file|
          while (chunk = file.read(1024 * 1024))
            yield chunk
          end
        end
      rescue Errno::ENOENT, Errno::EISDIR
        raise DownloadError, "Nothing stored at #{key}"
      end

      # The source is opened once and copied from what was opened, so a write
      # to the key meanwhile, which renames a new file into place, changes
      # nothing copied. With source_etag the copy is refused unless what was
      # opened is the file a caller inspected (#head).
      def copy(src_key:, dest_key:, content_type: nil, source_etag: nil)
        File.open(path_for(src_key), "rb") do |source|
          if source_etag && etag_of(source.stat) != source_etag
            raise UploadError, "#{src_key} changed after it was inspected"
          end

          write_atomically(path_for(dest_key)) { |file| IO.copy_stream(source, file) }
        end
      rescue SystemCallError, IOError => e
        raise UploadError, "Failed to copy #{src_key} to #{dest_key}: #{e.message}"
      end

      def delete(key:)
        FileUtils.rm_f(path_for(key))
      end

      def head(key:)
        path = path_for(key)
        return nil unless File.file?(path)

        stat = File.stat(path)
        {byte_size: stat.size, etag: etag_of(stat)}
      end

      # A key is checked against the root before it is signed, so a URL is
      # never minted for one the transfer would refuse.
      def download_url(key:, expires_in: 60, disposition: nil, content_type: nil)
        path_for(key)
        Transfer.url_for(:download, key: key, expires_in: expires_in,
          disposition: disposition, content_type: content_type)
      end

      def upload_url(key:, expires_in: 3600)
        path_for(key)
        Transfer.url_for(:upload, key: key, expires_in: expires_in)
      end

      def uploads? = Transfer.enabled?

      # A bucket expires what is left under a prefix by a lifecycle rule; a
      # disk has none, so this removes each file there older than
      # `older_than`, and the directories that leaves empty.
      def prune(prefix:, older_than:)
        dir = path_for(prefix)
        return unless File.directory?(dir)

        cutoff = Time.now - older_than
        Dir.glob(File.join(dir, "**", "*")).sort_by { -it.length }.each do |path|
          if File.file?(path)
            File.delete(path) if File.mtime(path) < cutoff
          elsif File.directory?(path) && Dir.empty?(path)
            Dir.rmdir(path)
          end
        rescue SystemCallError
          next
        end
      end

      # Where `key` is on disk. A key that would climb out of the root is
      # refused rather than resolved.
      def path_for(key)
        path = File.expand_path(key.to_s, root)
        raise ArgumentError, "#{key.inspect} is not a key in #{root}" unless path.start_with?("#{root}/")

        path
      end

      private

      # Create the empty file at `path`, and the directories above it. A prune
      # can remove a directory it finds empty between the two, so a directory
      # that vanishes before the file is in it is made again. Once the file is
      # there the directory is not empty, and no prune removes it.
      def create_beside(path, attempts: 3)
        FileUtils.mkdir_p(File.dirname(path))
        File.open(path, File::WRONLY | File::CREAT | File::EXCL) {}
        path
      rescue Errno::ENOENT
        (attempts -= 1).positive? ? retry : raise
      end

      # A file's etag: which file it is and how big and how recent. Every write
      # renames a new file into place, so a write since gives another.
      def etag_of(stat) = "#{stat.dev}-#{stat.ino}-#{stat.size}-#{stat.mtime.to_i}.#{stat.mtime.nsec}"

      def write_atomically(path)
        temporary = "#{path}.#{SecureRandom.hex(6)}.partial"
        File.open(create_beside(temporary), "wb") { |file| yield file }
        File.rename(temporary, path)
      ensure
        FileUtils.rm_f(temporary) if temporary && File.exist?(temporary)
      end
    end
  end
end
