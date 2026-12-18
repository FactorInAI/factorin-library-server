# The library's MCP endpoint, as the engine serves it (Mcp::Serving): an AI
# app connects with one of this server's access tokens (AccessToken) and is
# served the library's tools (FactorinLibrary::ToolRegistry::LIBRARY) over
# every library its user reaches.
#
# A browser page on another site is refused (FactorinLibrary.config
# .mcp_allowed_origins, none by default), as the transport asks of a server
# that may run on a person's own machine.
class McpController < ActionController::API
  include Mcp::Serving

  # POST /mcp
  def handle = serve_mcp

  # GET and DELETE /mcp
  def method_not_allowed = mcp_method_not_allowed

  private

  # Where the code answering is, at its commit, for a person who reaches this
  # server only through an AI app (AGPL section 13). serverInfo's websiteUrl
  # says the same (FactorinLibrary.config.mcp_website_url), where the
  # protocol version a client speaks carries it.
  def mcp_hints = ["This server is free software, and its source is at #{FactorinLibrary.source_link}."]
end
