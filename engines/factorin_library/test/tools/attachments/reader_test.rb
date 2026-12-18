# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# What factorin_read hands a model for an attachment's bytes. A binary over
# Attachments::Reader::LINK_THRESHOLD leaves by download URL wherever the
# store hands one out, well under the tool-call cap, since a model cannot use
# megabytes of base64; images and text stay inline, and a host's own API
# (.payload) keeps the base64.
class Attachments::ReaderTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Reading", owner: @owner)
    @root = Dir.mktmpdir("reader")
  end

  teardown { FileUtils.rm_rf(@root) }

  def disk(transfers:, &) =
    with_storage(FactorinLibrary::Storage::Disk.new(root: @root),
      disk_transfer_url: (transfers ? "https://library.example.test/storage" : nil), &)

  # The content item, which is what the read tool hands the reader.
  def attach(**) = @library.content_items.find(create_attachment!(library: @library, **).id)

  def binary(size) = attach(name: "blob.bin", bytes: Random.bytes(size), content_type: "application/zip")

  def read(item) = Attachments::Reader.call(item).structured_content

  test "a binary over the threshold comes back as a download URL where the store hands one out" do
    disk(transfers: true) do
      answer = read(binary(Attachments::Reader::LINK_THRESHOLD + 1))

      assert_match %r{\Ahttps://library\.example\.test/storage/}, answer[:download_url]
      assert_nil answer[:content_base64]
    end
  end

  test "a binary at the threshold comes back inline" do
    disk(transfers: true) do
      item = binary(Attachments::Reader::LINK_THRESHOLD)

      assert_equal item.to_facade.body, Base64.strict_decode64(read(item)[:content_base64])
    end
  end

  test "where the store hands out no URL a binary under the cap still comes back inline" do
    disk(transfers: false) do
      answer = read(binary(Attachments::Reader::LINK_THRESHOLD + 1))

      assert answer[:content_base64]
      assert_nil answer[:download_url]
    end
  end

  test "a text file over the threshold comes back as its text" do
    disk(transfers: true) do
      text = "a,b\n" * (Attachments::Reader::LINK_THRESHOLD / 4 + 1)
      item = attach(name: "rows.csv", bytes: text, content_type: "text/csv")

      assert_equal text, read(item)[:content]
    end
  end

  test "a host's own API keeps the base64 over the threshold" do
    disk(transfers: true) do
      payload = Attachments::Reader.payload(binary(Attachments::Reader::LINK_THRESHOLD + 1))

      assert payload[:content_base64]
      assert_nil payload[:download_url]
    end
  end
end
