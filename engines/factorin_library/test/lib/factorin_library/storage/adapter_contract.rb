# frozen_string_literal: true

# What every storage adapter answers the same way (FactorinLibrary::Storage::Base),
# included by each adapter's test, which supplies `storage`: a fresh adapter
# for the test. Nothing here asks which adapter it has.
module StorageAdapterContract
  def fresh_key(name = "object.bin") = "contract/#{SecureRandom.hex(6)}/#{name}"

  def store_bytes(key, bytes, content_type: "application/octet-stream", max_bytes: nil)
    storage.put(key: key, io: StringIO.new(bytes), content_type: content_type, max_bytes: max_bytes)
  end

  def self.included(base)
    base.class_eval do
      test "put stores the bytes and answers their SHA-256" do
        bytes = "hello, storage".b
        stored = fresh_key

        assert_equal Digest::SHA256.hexdigest(bytes), store_bytes(stored, bytes)
        assert_equal bytes, storage.get(key: stored)
        assert_equal Encoding::BINARY, storage.get(key: stored).encoding
      end

      # Larger than two S3 parts (8 MB each), so a multipart upload has two
      # full parts and a partial last one, in order.
      test "a body larger than a chunk is stored whole" do
        bytes = SecureRandom.bytes(17 * 1024 * 1024 + 17)
        stored = fresh_key

        store_bytes(stored, bytes)
        assert_equal bytes, storage.get(key: stored)
        assert_equal bytes.bytesize, storage.size(key: stored)
      end

      test "an empty body is an empty object" do
        stored = fresh_key

        store_bytes(stored, "")
        assert storage.exists?(key: stored)
        assert_equal 0, storage.size(key: stored)
        assert_equal "".b, storage.get(key: stored)
      end

      test "a body over max_bytes is refused and leaves nothing at the key" do
        stored = fresh_key

        assert_raises(FactorinLibrary::Storage::BodyTooLarge) { store_bytes(stored, "x" * 11, max_bytes: 10) }
        refute storage.exists?(key: stored)
      end

      test "a body at max_bytes is stored" do
        stored = fresh_key

        store_bytes(stored, "x" * 10, max_bytes: 10)
        assert_equal 10, storage.size(key: stored)
      end

      test "a stream whose head was already read is stored whole" do
        stored = fresh_key
        io = StringIO.new("abcdefghij")
        head = io.read(4)

        storage.put(key: stored, io: FactorinLibrary::Storage::PrefixedIO.new(head, io), content_type: "text/plain")
        assert_equal "abcdefghij", storage.get(key: stored)
      end

      test "put over an existing key replaces its bytes" do
        stored = fresh_key

        store_bytes(stored, "first")
        store_bytes(stored, "second")
        assert_equal "second", storage.get(key: stored)
      end

      test "stream yields the bytes in order" do
        bytes = SecureRandom.bytes(2 * 1024 * 1024 + 5)
        stored = fresh_key
        store_bytes(stored, bytes)

        streamed = +"".b
        storage.stream(key: stored) { |chunk| streamed << chunk }
        assert_equal bytes, streamed
      end

      test "reading a key with nothing at it is a DownloadError" do
        missing = fresh_key
        assert_raises(FactorinLibrary::Storage::DownloadError) { storage.get(key: missing) }
        assert_raises(FactorinLibrary::Storage::DownloadError) { storage.stream(key: missing) { nil } }
      end

      test "head answers the size, and nil when there is nothing" do
        stored = fresh_key
        store_bytes(stored, "12345")

        assert_equal 5, storage.head(key: stored)[:byte_size]
        assert_nil storage.head(key: fresh_key)
        refute storage.exists?(key: fresh_key)
        assert_nil storage.size(key: fresh_key)
      end

      test "copy duplicates the object, leaving the source" do
        source = fresh_key
        dest = fresh_key
        store_bytes(source, "copied bytes")

        storage.copy(src_key: source, dest_key: dest, content_type: "text/plain")
        assert_equal "copied bytes", storage.get(key: dest)
        assert_equal "copied bytes", storage.get(key: source)
      end

      test "a copy conditional on the source's etag copies the source it names" do
        source = fresh_key
        dest = fresh_key
        store_bytes(source, "pinned")

        storage.copy(src_key: source, dest_key: dest, source_etag: storage.head(key: source)[:etag])
        assert_equal "pinned", storage.get(key: dest)
      end

      test "a copy conditional on an etag the source no longer has is refused" do
        source = fresh_key
        store_bytes(source, "before")
        stale = storage.head(key: source)[:etag]
        store_bytes(source, "after, and longer")

        assert_raises(FactorinLibrary::Storage::UploadError) do
          storage.copy(src_key: source, dest_key: fresh_key, source_etag: stale)
        end
      end

      test "delete removes the object, and deleting nothing is not an error" do
        stored = fresh_key
        store_bytes(stored, "gone soon")

        storage.delete(key: stored)
        refute storage.exists?(key: stored)
        storage.delete(key: stored)
      end

      test "the provider is one a pointer may record" do
        assert_includes AttachmentSchemaV1::PROVIDERS, storage.provider
      end

      test "a pointer with no bucket, or this store's, is held here" do
        assert storage.holds?({"key" => "k"})
        assert storage.holds?({"key" => "k", "bucket" => storage.bucket})
      end
    end
  end
end
