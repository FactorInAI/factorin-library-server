require "test_helper"

# This host's MCP endpoint beyond the contract every host passes
# (McpContractTest): it serves the library's tools and no others, and it
# refuses what a server on a person's own machine must, a page on another
# site calling it from a browser.
class McpEndpointTest < ActionDispatch::IntegrationTest
  setup do
    owner = create_login!(email: email_for("endpoint-owner"))
    create_library!(name: "Endpoint", owner: owner)
    @secret = issue_secret!(user: owner, scopes: %w[content:read])
  end

  def post_rpc(method, headers: {})
    post "/mcp", params: {jsonrpc: "2.0", id: 1, method: method}.to_json,
      headers: {"Authorization" => "Bearer #{@secret}", "Content-Type" => "application/json"}.merge(headers)
    JSON.parse(response.body)
  end

  test "the tools served are the library's, and no others" do
    names = post_rpc("tools/list").dig("result", "tools").map { it["name"] }
    assert_equal FactorinLibrary::ToolRegistry::LIBRARY.map(&:tool_name).sort, names.sort
  end

  test "a browser page on another site is refused, and one on this server is not" do
    json = post_rpc("tools/list", headers: {"Origin" => "https://elsewhere.example"})
    assert_response :forbidden
    assert_equal "forbidden", json["error"]

    post_rpc("tools/list", headers: {"Origin" => "http://www.example.com"})
    assert_response :success
  end

  test "an origin the server allows is served" do
    FactorinLibrary.config.stub(:mcp_allowed_origins, %w[https://app.example]) do
      post_rpc("tools/list", headers: {"Origin" => "https://app.example"})
    end
    assert_response :success
  end

  test "there is no stream to open and no session to end" do
    get "/mcp"
    assert_response :method_not_allowed
    assert_equal "POST", response.headers["Allow"]

    delete "/mcp"
    assert_response :method_not_allowed
  end

  # AGPL section 13, for a person who reaches the server only through an AI
  # app: serverInfo's websiteUrl and the instructions both name the source.
  test "initialize reports the source at the running commit" do
    request = {
      jsonrpc: "2.0",
      id: 1,
      method: "initialize",
      params: {protocolVersion: "2025-06-18", capabilities: {}, clientInfo: {name: "test", version: "1"}}
    }
    post "/mcp", params: request.to_json,
      headers: {"Authorization" => "Bearer #{@secret}", "Content-Type" => "application/json"}
    result = JSON.parse(response.body)["result"]

    assert_equal FactorinLibrary.source_link, result.dig("serverInfo", "websiteUrl")
    assert_includes result["instructions"], FactorinLibrary.source_link
  end
end
