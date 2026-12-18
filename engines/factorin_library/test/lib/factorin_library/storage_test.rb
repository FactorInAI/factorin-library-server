# frozen_string_literal: true

require "test_helper"

# The interface's own rules: the key layout every adapter shares, and which
# adapter the environment names.
class FactorinLibrary::StorageTest < ActiveSupport::TestCase
  setup { @prefix = FactorinLibrary.config.storage_key_prefix }
  teardown { FactorinLibrary.config.storage_key_prefix = @prefix }

  test "an attachment's key is its library's, then the kind, the item and the version" do
    FactorinLibrary.config.storage_key_prefix = -> {}

    assert_equal "libraries/lib-1/attachments/item-2/3.png",
      FactorinLibrary::Storage.attachment_key(library_id: "lib-1", content_item_id: "item-2", version_number: 3, name: "Diagram.PNG")
  end

  test "an attachment's key carries no name beyond the extension, and none without one" do
    FactorinLibrary.config.storage_key_prefix = -> {}

    assert_equal "libraries/l/attachments/i/1",
      FactorinLibrary::Storage.attachment_key(library_id: "l", content_item_id: "i", version_number: 1, name: "Makefile")
  end

  test "a host's prefix leads every key" do
    FactorinLibrary.config.storage_key_prefix = -> { "staging" }

    assert_equal "staging/libraries/l/attachments/i/1.pdf",
      FactorinLibrary::Storage.attachment_key(library_id: "l", content_item_id: "i", version_number: 1, name: "a.pdf")
  end

  test "disk is the default, at the root the environment names" do
    storage = FactorinLibrary::Storage.from_env({"FACTORIN_STORAGE_ROOT" => "/srv/factorin"})

    assert_kind_of FactorinLibrary::Storage::Disk, storage
    assert_equal "/srv/factorin", storage.root
  end

  test "disk without a root keeps attachments under the host's storage directory" do
    storage = FactorinLibrary::Storage.from_env({"FACTORIN_STORAGE" => "disk"})

    assert_equal FactorinLibrary::Storage::Disk.default_root, storage.root
  end

  test "s3 needs a bucket" do
    error = assert_raises(ArgumentError) { FactorinLibrary::Storage.from_env({"FACTORIN_STORAGE" => "s3"}) }
    assert_includes error.message, "FACTORIN_S3_BUCKET"
  end

  test "an unknown adapter is refused by name" do
    error = assert_raises(ArgumentError) { FactorinLibrary::Storage.from_env({"FACTORIN_STORAGE" => "ftp"}) }
    assert_includes error.message, "ftp"
  end

  test "s3 is configured from the environment" do
    skip "this host does not bundle aws-sdk-s3" unless s3_sdk?

    storage = FactorinLibrary::Storage.from_env(
      "FACTORIN_STORAGE" => "s3", "FACTORIN_S3_BUCKET" => "library", "FACTORIN_S3_REGION" => "eu-west-1",
      "FACTORIN_S3_ENDPOINT" => "http://localhost:9000", "FACTORIN_S3_FORCE_PATH_STYLE" => "true"
    )
    assert_kind_of FactorinLibrary::Storage::S3, storage
    assert_equal "library", storage.bucket
    assert_equal({region: "eu-west-1", endpoint: "http://localhost:9000", force_path_style: true},
      storage.instance_variable_get(:@client_options))
  end

  test "s3 without the gem says which gem it needs" do
    skip "this host bundles aws-sdk-s3" if s3_sdk?

    error = assert_raises(LoadError) { FactorinLibrary::Storage::S3.new(bucket: "library") }
    assert_includes error.message, "aws-sdk-s3"
  end

  test "a stream whose head was read is read back whole, in any chunking" do
    io = FactorinLibrary::Storage::PrefixedIO.new("abc", StringIO.new("defgh"))

    assert_equal "ab", io.read(2)
    assert_equal "cde", io.read(3)
    assert_equal "fgh", io.read
    assert_equal 8, io.total_read
  end

  private

  def s3_sdk? = Gem.loaded_specs.key?("aws-sdk-s3")
end
