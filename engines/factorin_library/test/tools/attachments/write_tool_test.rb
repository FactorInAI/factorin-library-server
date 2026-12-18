# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# What the attachment write offers follows the host's store
# (FactorinLibrary::Storage::Base#uploads?): the upload by URL beside the
# bytes inline where the store mints upload URLs, the bytes inline alone
# where it does not (a disk), and a call that asks for a ticket there is told
# the way in there is.
class Attachments::WriteToolTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Attachments", owner: @owner)
    @context = tool_context(@owner)
    @root = Dir.mktmpdir("write-tool")
    Attachments::WriteTool.instance_variable_set(:@staging_pruned_at, nil)
  end

  teardown { FileUtils.rm_rf(@root) }

  def on_disk(&) = with_storage(FactorinLibrary::Storage::Disk.new(root: @root), &)

  def uploading(&) = on_disk { FactorinLibrary.storage.stub(:uploads?, true, &) }

  def write(**arguments) = Attachments::WriteTool.call(library: @library.slug, server_context: @context, **arguments)

  def offered_arguments = Attachments::WriteTool.to_h.dig(:inputSchema, :properties).keys

  test "on a disk the tool offers the bytes inline and nothing else" do
    on_disk do
      assert_includes offered_arguments, :content_base64
      assert_includes offered_arguments, :content
      refute_includes offered_arguments, :byte_size
      refute_includes offered_arguments, :upload_id
      refute_includes Attachments::WriteTool.description, "upload_url"
      assert_includes Attachments::WriteTool.description, "no upload by URL"
      assert_equal Attachments::WriteTool.description, Attachments::WriteTool.to_h[:description]
      assert_equal false, Attachments::WriteTool.to_h.dig(:inputSchema, :additionalProperties)
    end
  end

  test "where the store mints upload URLs the tool offers the ticket too" do
    uploading do
      assert_includes offered_arguments, :byte_size
      assert_includes offered_arguments, :upload_id
      assert_includes Attachments::WriteTool.description, "upload_url"
      assert_includes Attachments::WriteTool.to_h[:description], "upload_url"
    end
  end

  test "on a disk a call for a ticket is told to send the bytes inline, and nothing is written" do
    on_disk do
      assert_no_difference -> { @library.content_items.count } do
        out = write(name: "dataset.zip", byte_size: 319_782)

        assert out.error?
        assert_match(/no upload by URL/, response_text(out))
        assert_match(/content_base64/, response_text(out))
        assert_match(/content_base64/, response_text(write(upload_id: "anything")))
      end
    end
  end

  # The gem checks a call's arguments against the tool's schema before the
  # tool runs, so the schema checked is the full one even where the listed one
  # is not: otherwise a ticket asked for on a disk is refused as an unknown
  # argument, without the reason or the way in there is.
  test "on a disk a call for a ticket passes argument validation, to be told why there is none" do
    on_disk do
      assert_nothing_raised do
        Attachments::WriteTool.input_schema.validate_arguments({name: "dataset.zip", byte_size: 319_782})
        Attachments::WriteTool.input_schema.validate_arguments({upload_id: "anything"})
      end
    end
  end

  test "on a disk a call with no bytes is asked for them inline" do
    on_disk do
      text = response_text(write(name: "a.bin"))

      assert_match(/send the file's bytes as content_base64/, text)
      refute_match(/byte_size/, text)
    end
  end

  test "on a disk bytes over the tool-call cap are refused without pointing at an upload" do
    on_disk do
      text = response_text(write(name: "long.txt", content: "x" * (Attachments::WriteTool.max_bytes + 1)))

      assert_match(/over the #{Attachments::WriteTool.max_bytes}-byte tool-call limit/, text)
      refute_match(/byte_size/, text)
    end
  end

  test "bytes written inline are saved, attributed to the tool's surface" do
    on_disk do
      out = write(name: "tides.csv", content: "hour,height\n6,2.1\n", message: "Added the table")

      refute out.error?, response_text(out)
      item = @library.content_items.find_by!(name: "tides.csv")
      assert_equal "attachment", item.kind
      assert_equal ["mcp", "Added the table", @owner.id], [item.current_version.source, item.current_version.message, item.current_version.user_id]
    end
  end

  def serving_transfers(&) = with_storage(FactorinLibrary::Storage::Disk.new(root: @root), disk_transfer_url: "https://library.example.test/storage", &)

  test "on a disk whose host serves transfers a file over the cap goes up by URL and is saved" do
    serving_transfers do
      assert_includes offered_arguments, :byte_size
      ticket = JSON.parse(response_text(write(name: "dataset.zip", byte_size: 12)))
      token = ticket["upload_url"].delete_prefix("https://library.example.test/storage/")
      staged = FactorinLibrary::Storage::Transfer.read(:upload, token).fetch("key")
      FactorinLibrary.storage.put(key: staged, io: StringIO.new("zip bytes!!!"), content_type: "application/zip")

      out = Attachments::WriteTool.call(upload_id: ticket["upload_id"], server_context: @context)

      refute out.error?, response_text(out)
      item = @library.content_items.find_by!(name: "dataset.zip")
      assert_equal "zip bytes!!!", Attachment.facade_from(item).body
      refute FactorinLibrary.storage.exists?(key: staged)
    end
  end

  test "a ticket on a disk prunes what abandoned tickets left behind" do
    serving_transfers do
      abandoned = FactorinLibrary::Storage.prefixed_key("#{Attachments::WriteTool::STAGING_PREFIX}/#{@library.id}/abandoned")
      FactorinLibrary.storage.put(key: abandoned, io: StringIO.new("left"), content_type: "application/octet-stream")
      long_ago = Time.now - (3 * Attachments::WriteTool::TICKET_TTL)
      File.utime(long_ago, long_ago, FactorinLibrary.storage.path_for(abandoned))

      write(name: "dataset.zip", byte_size: 12)
      refute FactorinLibrary.storage.exists?(key: abandoned)

      FactorinLibrary.storage.put(key: abandoned, io: StringIO.new("left"), content_type: "application/octet-stream")
      File.utime(long_ago, long_ago, FactorinLibrary.storage.path_for(abandoned))
      write(name: "dataset.zip", byte_size: 12)
      assert FactorinLibrary.storage.exists?(key: abandoned), "a second ticket within the hour does not scan again"
    end
  end

  test "a text item is not replaced as an attachment" do
    note = create_note!(library: @library, name: "Plain.md", user: @owner).item

    assert_match(/is a note, not an attachment/, response_text(write(id: note.id, content: "x")))
  end
end
