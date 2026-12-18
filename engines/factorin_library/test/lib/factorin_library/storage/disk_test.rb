# frozen_string_literal: true

require "test_helper"
require_relative "adapter_contract"

# The disk adapter, on a directory of its own for each test.
class FactorinLibrary::Storage::DiskTest < ActiveSupport::TestCase
  include StorageAdapterContract

  setup { @root = Dir.mktmpdir("factorin-storage") }
  teardown { FileUtils.rm_rf(@root) }

  def storage = @storage ||= FactorinLibrary::Storage::Disk.new(root: @root)

  test "a key is a file under the root" do
    store_bytes("libraries/1/attachments/2/1.png", "png")

    assert_equal "png", File.binread(File.join(@root, "libraries/1/attachments/2/1.png"))
  end

  test "a key that climbs out of the root is refused" do
    assert_raises(ArgumentError) { store_bytes("../outside.bin", "x") }
    assert_raises(ArgumentError) { storage.get(key: "a/../../outside.bin") }
    refute File.exist?(File.join(File.dirname(@root), "outside.bin"))
  end

  test "a refused body leaves no partial file behind" do
    assert_raises(FactorinLibrary::Storage::BodyTooLarge) { store_bytes("big/one.bin", "x" * 20, max_bytes: 5) }

    assert_empty Dir.glob(File.join(@root, "**", "*")).select { File.file?(it) }
  end

  test "a failed write keeps the bytes already at the key" do
    store_bytes("kept.txt", "original")
    failing = Object.new
    def failing.read(*) = raise(IOError, "connection reset")

    assert_raises(FactorinLibrary::Storage::UploadError) do
      storage.put(key: "kept.txt", io: failing, content_type: "text/plain")
    end
    assert_equal "original", storage.get(key: "kept.txt")
  end

  def serving_transfers(&) = FactorinLibrary.config.stub(:disk_transfer_url, "https://library.example.test/storage/", &)

  def token_of(url) = url.delete_prefix("https://library.example.test/storage/")

  test "a disk whose host serves no transfers mints no URLs" do
    store_bytes("file.txt", "x")

    FactorinLibrary.config.stub(:disk_transfer_url, nil) do
      assert_nil storage.download_url(key: "file.txt")
      assert_nil storage.upload_url(key: "file.txt")
      refute storage.uploads?
    end
    assert_nil storage.bucket
    assert_equal "local", storage.provider
  end

  test "where its host serves transfers a disk mints URLs, each for one key and one direction" do
    serving_transfers do
      assert storage.uploads?
      upload = storage.upload_url(key: "staged/one.bin")
      download = storage.download_url(key: "kept/two.pdf", disposition: "attachment")

      assert_match %r{\Ahttps://library\.example\.test/storage/[^/]+\z}, upload
      assert_equal({"key" => "staged/one.bin"}, FactorinLibrary::Storage::Transfer.read(:upload, token_of(upload)))
      assert_nil FactorinLibrary::Storage::Transfer.read(:download, token_of(upload))
      assert_equal({"key" => "kept/two.pdf", "disposition" => "attachment"},
        FactorinLibrary::Storage::Transfer.read(:download, token_of(download)))
      assert_nil FactorinLibrary::Storage::Transfer.read(:upload, token_of(download))
    end
  end

  test "a transfer token is refused once expired, or altered" do
    serving_transfers do
      url = storage.upload_url(key: "staged/one.bin", expires_in: 60)

      assert_nil FactorinLibrary::Storage::Transfer.read(:upload, "#{token_of(url)}x")
      assert_nil FactorinLibrary::Storage::Transfer.read(:upload, "not a token")
      travel 61.seconds do
        assert_nil FactorinLibrary::Storage::Transfer.read(:upload, token_of(url))
      end
    end
  end

  test "no URL is minted for a key that climbs out of the root" do
    serving_transfers do
      assert_raises(ArgumentError) { storage.upload_url(key: "../outside.bin") }
      assert_raises(ArgumentError) { storage.download_url(key: "a/../../outside.bin") }
    end
  end

  test "pruning removes what is older than the cutoff under the prefix, and nothing else" do
    store_bytes("scratch/lib-1/old.bin", "old")
    store_bytes("scratch/lib-2/stale.bin", "stale")
    store_bytes("scratch/lib-1/new.bin", "new")
    store_bytes("kept/old.bin", "kept")
    two_hours_ago = Time.now - 7200
    %w[scratch/lib-1/old.bin scratch/lib-2/stale.bin kept/old.bin].each do |key|
      File.utime(two_hours_ago, two_hours_ago, storage.path_for(key))
    end

    storage.prune(prefix: "scratch", older_than: 3600)

    refute storage.exists?(key: "scratch/lib-1/old.bin")
    refute File.exist?(File.join(@root, "scratch/lib-2"))
    assert storage.exists?(key: "scratch/lib-1/new.bin")
    assert storage.exists?(key: "kept/old.bin")
    storage.prune(prefix: "nothing-here", older_than: 3600)
  end

  test "a write whose directory a prune removes before the write is in it makes the directory again" do
    created = 0
    original = FileUtils.method(:mkdir_p)
    FileUtils.stub(:mkdir_p, ->(dir, **opts) {
      original.call(dir, **opts)
      FileUtils.rm_rf(dir) if (created += 1) == 1
    }) do
      store_bytes("staged/abc/file.bin", "landed")
    end

    assert_equal "landed", storage.get(key: "staged/abc/file.bin")
    assert_equal 2, created
  end

  test "a relative root is fixed when the adapter is built" do
    Dir.chdir(@root) do
      relative = FactorinLibrary::Storage::Disk.new(root: "nested")
      assert_equal File.join(Dir.pwd, "nested"), relative.root
    end
  end
end
