require "test_helper"
require "net/http"
require "tmpdir"

# The library's MCP contract, spoken over HTTP to each host's own endpoint
# with each host's own credential (FactorinLibrary::TestHost#issue_secret!
# and #mcp_endpoint): an AI app connects, lists the tools, lists the
# libraries, reads a note, searches, and is refused a tool its token has no
# grant for. With a token that writes, it creates, revises, moves, archives
# and writes an attachment, is refused a write over a version it never read,
# reads a note's history and rolls it back, and a viewer is refused each
# write. A host may serve more tools than these; every host serves these.
class McpContractTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_login!(email: email_for("mcp-owner"))
    @library = create_library!(name: "Harbor notes", owner: @owner)
    @note = create_note!(library: @library, name: "Tides", body: "The HARBOR fills at dawn.", user: @owner)
    @secret = issue_secret!(user: @owner, scopes: %w[content:read])
    endpoint = mcp_endpoint
    host! endpoint[:host] if endpoint[:host]
    @path = endpoint[:path]
  end

  def rpc(method, params = nil, secret: @secret)
    body = {jsonrpc: "2.0", id: 1, method: method}
    body[:params] = params if params
    post @path, params: body.to_json, headers: {
      "Authorization" => "Bearer #{secret}",
      "Content-Type" => "application/json",
      "Accept" => "application/json, text/event-stream"
    }
    response.body.present? ? JSON.parse(response.body) : nil
  end

  def call_tool(name, arguments = {}, secret: @secret)
    rpc("tools/call", {name: name, arguments: arguments}, secret: secret)
  end

  def tool_name(bare) = "#{FactorinLibrary::Brand::MCP_TOOL_NAMESPACE}#{bare}"

  test "an AI app connects and is told the libraries it reaches" do
    json = rpc("initialize", {protocolVersion: "2025-06-18", capabilities: {},
                              clientInfo: {name: "contract", version: "1"}})

    assert_response :success
    assert_equal FactorinLibrary::Brand::MCP_SERVER_NAME, json.dig("result", "serverInfo", "name")
    assert_equal({"listChanged" => false}, json.dig("result", "capabilities", "tools"))
    assert_includes json.dig("result", "instructions"), @library.slug
  end

  READS = %w[list_libraries list search links list_skills read history].freeze
  WRITES = %w[create write write_attachment move archive].freeze

  test "the library's tools are listed, each titled and closed" do
    tools = rpc("tools/list").dig("result", "tools")
    names = tools.map { it["name"] }

    FactorinLibrary::ToolRegistry::LIBRARY.each { assert_includes names, it.tool_name }
    assert_equal (READS + WRITES).map { tool_name(it) }.sort, FactorinLibrary::ToolRegistry::LIBRARY.map(&:tool_name).sort
    tools.select { FactorinLibrary::ToolRegistry::LIBRARY.map(&:tool_name).include?(it["name"]) }.each do |tool|
      assert tool["title"].present?, "#{tool["name"]} has a title"
      assert_equal false, tool.dig("inputSchema", "additionalProperties"), "#{tool["name"]} takes no argument it does not name"
      read = READS.map { tool_name(it) }.include?(tool["name"])
      assert_equal read, tool.dig("annotations", "readOnlyHint"), "#{tool["name"]} is #{read ? "a read" : "a write"}"
    end
  end

  # The attachment write offers an upload by URL exactly where the host's
  # store mints one, and the inline way everywhere.
  test "the attachment write offers what the host's storage can take" do
    tool = rpc("tools/list").dig("result", "tools").find { it["name"] == tool_name("write_attachment") }
    arguments = tool.dig("inputSchema", "properties").keys

    assert_includes arguments, "content_base64"
    assert_includes arguments, "content"
    assert_equal FactorinLibrary.storage.uploads?, arguments.include?("byte_size")
    assert_equal FactorinLibrary.storage.uploads?, arguments.include?("upload_id")
    assert_equal FactorinLibrary.storage.uploads?, tool["description"].include?("upload_url")
  end

  test "the shelf lists the library by its slug" do
    text = call_tool(tool_name("list_libraries")).dig("result", "content", 0, "text")
    assert_includes text, @library.slug
  end

  test "a note is read by its id" do
    result = call_tool(tool_name("read"), {id: @note.id})["result"]

    refute result["isError"], result.dig("content", 0, "text")
    assert_equal "note", result.dig("structuredContent", "kind")
    assert_equal "Tides.md", result.dig("structuredContent", "path")
    assert_includes result.dig("structuredContent", "payload", "body"), "HARBOR fills at dawn"
  end

  test "a search finds the note's line" do
    result = call_tool(tool_name("search"), {query: "harbor", library: @library.slug})["result"]

    refute result["isError"], result.dig("content", 0, "text")
    hits = result.dig("structuredContent", "results")
    assert_equal [@note.id], hits.map { it["id"] }
    assert_equal @library.slug, hits.first["library"]
    assert_includes hits.first["matches"].map { it["text"] }.join, "HARBOR"
  end

  test "a token without the grant a tool needs is refused at the door" do
    write_only = issue_secret!(user: @owner, scopes: %w[content:write])
    json = call_tool(tool_name("read"), {id: @note.id}, secret: write_only)

    assert_response :forbidden
    assert_equal "insufficient_scope", json["error"]
    assert_includes response.headers["WWW-Authenticate"], %(error="insufficient_scope")
  end

  test "a tool call whose params are not an object is answered, not crashed on" do
    [[], "bad"].each do |params|
      post @path, params: {jsonrpc: "2.0", id: 1, method: "tools/call", params: params}.to_json, headers: {
        "Authorization" => "Bearer #{@secret}",
        "Content-Type" => "application/json",
        "Accept" => "application/json, text/event-stream"
      }

      assert response.status < 500, "params #{params.inspect} answered #{response.status}"
      assert JSON.parse(response.body)["error"].present?, "params #{params.inspect} is reported as an error"
    end
  end

  test "a request with no credential the host recognizes is refused" do
    rpc("tools/list", secret: "not-a-secret-this-host-issued")

    assert_response :unauthorized
    assert_includes response.headers["WWW-Authenticate"], "Bearer"
  end

  test "a stranger reaches nothing in the library" do
    stranger = create_login!(email: email_for("mcp-stranger"))
    result = call_tool(tool_name("read"), {id: @note.id}, secret: issue_secret!(user: stranger, scopes: %w[content:read]))["result"]

    assert result["isError"]
    refute_includes result.to_json, "HARBOR"
  end

  # ── Writes ─────────────────────────────────────────────────────────────────

  def writer_secret = @writer_secret ||= issue_secret!(user: @owner, scopes: %w[content:read content:write])

  # A write tool's result, called with a token that writes (`secret`).
  def write!(bare, arguments, secret: writer_secret)
    call_tool(tool_name(bare), arguments, secret: secret)["result"]
  end

  def said(result) = result.dig("content", 0, "text")

  def note_item = ContentItem.find(@note.id)

  test "an AI app creates a note, a prompt, a skill and a folder" do
    folder = write!("create", {kind: "folder", name: "Logs", library: @library.slug})
    refute folder["isError"], said(folder)
    logs = @library.folders.find_by!(name: "Logs")

    note = write!("create", {kind: "note", name: "Dawn.md", body: "Gulls at first light.", folder_id: logs.id,
                             message: "Logged the morning"})
    refute note["isError"], said(note)
    prompt = write!("create", {kind: "prompt", name: "Summarize tides.md", body: "Summarize the tides.", library: @library.slug})
    refute prompt["isError"], said(prompt)
    skill = write!("create", {kind: "skill", name: "tide-tables", description: "Reads a tide table and says when the harbor fills.",
                              body: "Read the table.", library: @library.slug})
    refute skill["isError"], said(skill)

    dawn = @library.content_items.find_by!(name: "Dawn.md")
    assert_equal ["note", logs.id, "Logs/Dawn.md"], [dawn.kind, dawn.folder_id, dawn.path]
    assert_equal "mcp", dawn.current_version.source
    assert_equal "Logged the morning", dawn.current_version.message
    assert_equal "prompt", @library.content_items.find_by!(name: "Summarize tides.md").kind
    assert_equal "skill", @library.folders.find_by!(name: "tide-tables").kind
  end

  test "an AI app revises a note by edits and by payload, each a version of its own" do
    edited = write!("write", {id: @note.id, edits: [{old_text: "at dawn", new_text: "at dusk"}], message: "Turned the tide"})
    refute edited["isError"], said(edited)
    assert_includes note_item.current_payload["body"], "The HARBOR fills at dusk."
    assert_equal ["mcp", "Turned the tide"], [note_item.current_version.source, note_item.current_version.message]

    replaced = write!("write", {id: @note.id, payload: {body: "The harbor is empty at noon."}})
    refute replaced["isError"], said(replaced)
    assert_includes note_item.current_payload["body"], "The harbor is empty at noon."
    refute_includes note_item.current_payload["body"], "HARBOR"
    assert_equal 3, note_item.current_version.version_number
  end

  # The version guard, end to end: a read hands out the file's version, and a
  # write that sends it back lands only on what was read.
  test "two AI apps read a note, the first writes, and the second's write on the old version is refused" do
    first_read = call_tool(tool_name("read"), {id: @note.id}).dig("result", "structuredContent", "version")
    second_read = call_tool(tool_name("read"), {id: @note.id}).dig("result", "structuredContent", "version")
    assert_equal [1, 1], [first_read, second_read]

    first = write!("write", {id: @note.id, payload: {body: "The first app's tide."}, base_version: first_read})
    refute first["isError"], said(first)

    second = write!("write", {id: @note.id, payload: {body: "The second app's tide."}, base_version: second_read})

    assert second["isError"], said(second)
    assert_match(/Changed since you read it \(now version 2, by .+ through .+\)\. Nothing was written\. Read it again and reapply your change\./, said(second))
    assert_equal 2, note_item.current_version.version_number
    assert_includes note_item.current_payload["body"], "The first app's tide."
  end

  test "an AI app lists a note's history, reads an earlier version and rolls back to it" do
    write!("write", {id: @note.id, payload: {body: "The harbor is empty at noon."}, message: "Noon"})

    history = call_tool(tool_name("history"), {id: @note.id})["result"]
    refute history["isError"], said(history)
    newest, oldest = history.dig("structuredContent", "versions")
    assert_equal [2, 1], [newest["version"], oldest["version"]]
    assert_equal [PersonNameHelper.of(@owner), "Noon"], [newest["by"], newest["message"]]
    assert newest["through"].present? && newest["at"].present?

    earlier = call_tool(tool_name("read"), {id: @note.id, version: 1}).dig("result", "structuredContent")
    assert_includes earlier.dig("payload", "body"), "HARBOR fills at dawn"
    assert_equal [1, 2], [earlier["version"], earlier["current_version"]]

    rolled = write!("write", {id: @note.id, restore_version: 1})
    refute rolled["isError"], said(rolled)
    assert_includes note_item.current_payload["body"], "HARBOR fills at dawn"
    assert_equal ["rollback", 1], [note_item.current_version.source, note_item.current_version.rollback_version_number]
  end

  test "an AI app moves, renames and archives a note" do
    write!("create", {kind: "folder", name: "Archive", library: @library.slug})
    shelf = @library.folders.find_by!(name: "Archive")

    moved = write!("move", {id: @note.id, name: "Old tides.md", folder_id: shelf.id})
    refute moved["isError"], said(moved)
    assert_equal "Archive/Old tides.md", note_item.path

    archived = write!("archive", {id: @note.id})
    refute archived["isError"], said(archived)
    assert note_item.is_archived
  end

  # Inline, which every store takes; the file lands on the host's storage,
  # a disk or an S3 bucket.
  test "an AI app writes an attachment inline, on the host's storage" do
    attachment_inline_round_trip(FactorinLibrary.storage)
  end

  test "an AI app writes an attachment inline, on an S3-compatible store" do
    s3 = require_s3_test_storage
    with_storage(s3) { attachment_inline_round_trip(s3) }
  end

  # By upload URL, which only a store that mints one offers: the ticket, the
  # PUT, and the call that saves it.
  test "an AI app writes an attachment by upload URL on an S3-compatible store" do
    s3 = require_s3_test_storage
    with_storage(s3) do
      ticket = JSON.parse(said(write!("write_attachment", {name: "soundings.bin", byte_size: 9, library: @library.slug})))
      uri = URI(ticket["upload_url"])
      put = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https") do |http|
        http.request(Net::HTTP::Put.new(uri), "fathoms!!")
      end
      assert_equal "200", put.code

      saved = write!("write_attachment", {upload_id: ticket["upload_id"]})
      refute saved["isError"], said(saved)
      item = @library.content_items.find_by!(name: "soundings.bin")
      assert_equal "fathoms!!", s3.get(key: item.current_payload.dig("file", "key"))
    end
  end

  # A store that mints no upload URLs lists no ticket, and a call that asks
  # for one anyway reaches the tool and is told what to send instead, rather
  # than being refused as an unknown argument before it runs.
  test "an AI app asking for an upload URL on a disk is told to send the bytes inline" do
    Dir.mktmpdir("mcp-contract-disk") do |root|
      with_storage(FactorinLibrary::Storage::Disk.new(root: root)) do
        [{name: "soundings.bin", byte_size: 9, library: @library.slug}, {upload_id: "anything"}].each do |arguments|
          refused = write!("write_attachment", arguments)

          assert refused["isError"], said(refused)
          assert_match(/no upload by URL/, said(refused))
          assert_match(/content_base64/, said(refused))
        end
        assert_nil @library.content_items.find_by(name: "soundings.bin")
      end
    end
  end

  def attachment_inline_round_trip(storage)
    csv = "hour,height\n6,2.1\n"
    created = write!("write_attachment", {name: "tides.csv", content: csv, library: @library.slug, message: "Added the table"})
    refute created["isError"], said(created)
    item = @library.content_items.find_by!(name: "tides.csv")
    assert_equal ["attachment", "mcp", "Added the table"], [item.kind, item.current_version.source, item.current_version.message]

    png = write!("write_attachment", {id: item.id, content_base64: Base64.strict_encode64(sample_png)})
    refute png["isError"], said(png)
    file = item.reload.current_payload["file"]
    assert_equal storage.provider, file["provider"]
    assert_equal sample_png.bytesize, file["byte_size"]
  end

  test "a viewer is refused every write, and nothing changes" do
    viewer = create_login!(email: email_for("mcp-viewer"))
    add_member!(@library, viewer, role: "viewer")
    secret = issue_secret!(user: viewer, scopes: %w[content:read content:write])
    folder = create_folder!(library: @library, name: "Charts")
    before = note_item.attributes.slice("name", "folder_id", "is_archived")

    refusals = {
      "a note" => ["create", {kind: "note", name: "Nope.md", body: "x", library: @library.slug}],
      "a prompt" => ["create", {kind: "prompt", name: "Nope prompt.md", body: "x", library: @library.slug}],
      "a skill" => ["create", {kind: "skill", name: "nope-skill", description: "Nothing.", body: "x", library: @library.slug}],
      "a folder" => ["create", {kind: "folder", name: "Nope", library: @library.slug}],
      "edits" => ["write", {id: @note.id, edits: [{old_text: "dawn", new_text: "dusk"}]}],
      "a payload" => ["write", {id: @note.id, payload: {body: "x"}}],
      "a rollback" => ["write", {id: @note.id, restore_version: 1}],
      "a move" => ["move", {id: @note.id, folder_id: folder.id}],
      "an archive" => ["archive", {id: @note.id}],
      "an attachment" => ["write_attachment", {name: "nope.txt", content: "x", library: @library.slug}]
    }

    assert_no_difference [-> { @library.content_items.count }, -> { @library.folders.count }, -> { ContentVersion.count }] do
      refusals.each do |what, (bare, arguments)|
        result = write!(bare, arguments, secret: secret)
        assert result["isError"], "a viewer's #{what} is refused"
        assert_match(/read-only/, said(result), "a viewer is told why #{what} is refused")
      end
    end
    assert_equal before, note_item.attributes.slice("name", "folder_id", "is_archived")
    assert_includes note_item.current_payload["body"], "The HARBOR fills at dawn."
  end
end
