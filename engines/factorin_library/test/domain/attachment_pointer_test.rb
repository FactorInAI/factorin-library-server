# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The pointer is the one place that answers "where did these bytes land", for
# both the upload path and the copy path. What it records is the storage
# adapter's: its provider, and its bucket when it has one. Both kinds of store
# are stood in here, whatever the host is configured with, because a stale
# bucket does its damage on the one a host's suite does not use.
class AttachmentPointerTest < ActiveSupport::TestCase
  # A store that answers what an S3 one would, and stores nothing.
  class BucketStore < FactorinLibrary::Storage::Base
    def initialize(bucket)
      super()
      @bucket = bucket
    end

    attr_reader :bucket

    def provider = "s3"
  end

  def on_disk(&block)
    Dir.mktmpdir { |root| with_storage(FactorinLibrary::Storage::Disk.new(root: root), &block) }
  end

  def as_s3(bucket: "factorin-blobs", &block) = with_storage(BucketStore.new(bucket), &block)

  test "a local pointer names no bucket" do
    pointer = on_disk do
      AttachmentPointer.describe(key: "attachments/a/b/1.png", content_type: "image/png", byte_size: 12, etag: "e")
    end

    assert_equal "local", pointer["provider"]
    refute pointer.key?("bucket"), "there is no bucket to name on a disk"
    assert_equal 12, pointer["byte_size"]
  end

  test "an s3 pointer names the configured bucket" do
    pointer = as_s3 do
      AttachmentPointer.describe(key: "attachments/a/b/1.png", content_type: "image/png", byte_size: 12, etag: "e")
    end

    assert_equal "s3", pointer["provider"]
    assert_equal "factorin-blobs", pointer["bucket"]
  end

  test "byte_size is an Integer, because the schema insists on one" do
    pointer = AttachmentPointer.describe(key: "k", content_type: "text/plain", byte_size: "12", etag: "e")

    assert_equal 12, pointer["byte_size"]
    AttachmentSchemaV1.validate!("file" => pointer)
  end

  # The copy path's whole reason for existing: the bytes have just been
  # duplicated into a key this host owns, so the origin's bucket must not ride
  # along and leave the copy reading someone else's object.
  test "repoint replaces the key and the origin's bucket, keeping the file's own facts" do
    origin = {
      "provider" => "s3", "bucket" => "someone-elses-bucket",
      "key" => "attachments/origin/1.png", "content_type" => "image/png",
      "byte_size" => 4096, "etag" => "abc123"
    }

    copied = as_s3 { AttachmentPointer.repoint(origin, key: "attachments/copy/1.png") }

    assert_equal "attachments/copy/1.png", copied["key"]
    assert_equal "factorin-blobs", copied["bucket"]
    assert_equal "image/png", copied["content_type"]
    assert_equal 4096, copied["byte_size"]
    assert_equal "abc123", copied["etag"]
  end

  test "repointing an s3 pointer onto a disk drops the bucket entirely" do
    origin = {
      "provider" => "s3", "bucket" => "someone-elses-bucket", "key" => "attachments/origin/1.png",
      "content_type" => "image/png", "byte_size" => 4096, "etag" => "abc123"
    }

    copied = on_disk { AttachmentPointer.repoint(origin, key: "attachments/copy/1.png") }

    assert_equal "local", copied["provider"]
    refute copied.key?("bucket"), "a stale bucket must not survive the copy"
    AttachmentSchemaV1.validate!("file" => copied)
  end
end
