require "test_helper"
require "tmpdir"

# A file too large for a tool call, end to end on this server's disk: the
# write tool hands out an upload URL this server serves (config/routes.rb,
# StorageTransfersController), the file is PUT there, the ticket is redeemed,
# and the read tool hands back a download URL that gives the bytes back.
class StorageTransferTest < ActionDispatch::IntegrationTest
  setup do
    owner = create_login!(email: email_for("transfer-owner"))
    @library = create_library!(name: "Transfers", owner: owner)
    @secret = issue_secret!(user: owner, scopes: %w[content:read content:write])
    @root = Dir.mktmpdir("library-server-storage")
  end

  teardown { FileUtils.rm_rf(@root) }

  def call_tool(name, arguments)
    post "/mcp", params: {jsonrpc: "2.0", id: 1, method: "tools/call", params: {name: name, arguments: arguments}}.to_json,
      headers: {"Authorization" => "Bearer #{@secret}", "Content-Type" => "application/json"}
    result = JSON.parse(response.body).fetch("result")
    refute result["isError"], result.dig("content", 0, "text")
    result.dig("content", 0, "text")
  end

  def path_of(url) = URI(url).path

  test "a file over the tool-call limit goes up by URL and comes back down by URL" do
    bytes = Random.bytes(64)
    with_storage(FactorinLibrary::Storage::Disk.new(root: @root)) do
      FactorinLibrary.config.stub(:disk_transfer_url, "http://www.example.com/storage") do
        FactorinLibrary.config.stub(:mcp_inline_bytes, 16) do
          ticket = JSON.parse(call_tool("factorin_write_attachment", {library: @library.slug, name: "noise.bin", byte_size: bytes.bytesize}))

          put path_of(ticket["upload_url"]), params: bytes, headers: {"Content-Type" => "application/octet-stream"}
          assert_response :ok
          assert_match(/Created attachment/, call_tool("factorin_write_attachment", {upload_id: ticket["upload_id"]}))

          item = @library.content_items.find_by!(name: "noise.bin")
          link = JSON.parse(call_tool("factorin_read", {id: item.id}))
          get path_of(link.fetch("download_url"))
        end
      end
    end

    assert_response :ok
    assert_equal bytes, response.body.b
  end
end
