# frozen_string_literal: true

module Mcp
  # The MCP endpoint: Streamable HTTP, stateless. One JSON-RPC request in, one
  # JSON response out, no session and no SSE, so there is nothing to lose
  # between requests and nothing to pin to a server.
  #
  # A host's controller includes it and routes POST to an action that calls
  # #serve_mcp, which refuses a browser page from another site (#mcp_origin_allowed?),
  # a request with no credential the host recognizes
  # (FactorinLibrary.authenticate_bearer), and a tool call the credential has
  # no grant for, then serves the request. GET and DELETE answer 405
  # (#mcp_method_not_allowed): stateless means no stream to open and no
  # session to end, and 405 is what tells a client so.
  #
  # A host with endpoints of its own (another credential, other tools, a
  # request log) overrides the hooks below, or calls #serve_mcp_request after
  # its own refusals:
  #
  #   mcp_credential        the credential the request carries, or nil
  #   mcp_tools             the tools served (FactorinLibrary::ToolRegistry::LIBRARY)
  #   mcp_server_context    the FactorinLibrary::ToolContext every tool gets
  #   mcp_instructions      what the model is told at initialize
  #   mcp_hints             sentences a host adds to those instructions
  #   mcp_configuration     the gem's configuration (an instrumentation hook)
  #   handle_mcp_json(body) one request's JSON in, its JSON out (or nil)
  module Serving
    extend ActiveSupport::Concern

    private

    # The whole endpoint: the refusals, then the request.
    def serve_mcp
      return refuse_mcp_origin unless mcp_origin_allowed?
      return refuse_mcp_unauthenticated unless mcp_credential

      missing = mcp_missing_scope(request.raw_post)
      return refuse_mcp_insufficient_scope(missing) if missing

      serve_mcp_request
    end

    # One JSON-RPC request in, one JSON response out. A notification yields no
    # body and is acked with 202.
    def serve_mcp_request
      return refuse_mcp_origin unless mcp_origin_allowed?

      json = handle_mcp_json(request.raw_post)
      json.nil? ? head(:accepted) : render(json: json)
    end

    def handle_mcp_json(body) = mcp_server.handle_json(body)

    # GET and DELETE on the endpoint.
    def mcp_method_not_allowed
      response.set_header("Allow", "POST")
      head :method_not_allowed
    end

    def mcp_server
      MCP::Server.new(
        # name, title, description, icons and websiteUrl — everything a client
        # renders about the server before the first tool call.
        **Mcp::ServerBranding.server_info,
        version: "1.0.0",
        instructions: mcp_instructions,
        tools: mcp_tools,
        # Tools only, and no listChanged. The gem's default advertises
        # tools/prompts/resources all with listChanged: true, and every part of
        # that is a promise this endpoint cannot keep: it serves no prompts and
        # no resources, and the transport is stateless — one request, one
        # response, no stream — so there is no channel on which to ever send
        # notifications/tools/list_changed. A client told the list is watched
        # may cache its manifest and wait for a notification that cannot come,
        # which is how a rename becomes a client calling tools that no longer
        # exist. Saying false means it re-reads the list when it reconnects.
        capabilities: {tools: {listChanged: false}},
        configuration: mcp_configuration,
        server_context: mcp_server_context
      )
    end

    # instrument_server_context stays FALSE: the context holds a live
    # credential, and the gem's own comment warns the hash may reach a tracing
    # backend.
    def mcp_configuration = MCP::Configuration.new

    def mcp_tools = FactorinLibrary::ToolRegistry::LIBRARY

    def mcp_server_context
      @mcp_server_context ||= FactorinLibrary::ToolContext.new(
        current_user: mcp_credential.user,
        credential: mcp_credential,
        # Lazy — see ToolContext#content_scope. tools/list must not pay for a
        # scope it never reads.
        content_scope: -> { mcp_reachable.content_items.active }
      )
    end

    # The credential the request's bearer secret authenticates, or nil.
    def mcp_credential
      return @mcp_credential if defined?(@mcp_credential)

      @mcp_credential = FactorinLibrary.authenticate_bearer(mcp_bearer_secret)
    end

    def mcp_bearer_secret = request.authorization.to_s.split(" ").last

    def mcp_reachable = @mcp_reachable ||= ReachableLibraries.for(mcp_credential.user)

    # The shelf, as the model reads it at connection time: each library's
    # name, its slug and whether it can be written. Then how the library is
    # read (FactorinLibrary::LibraryAccess), what a host adds (#mcp_hints),
    # and the one house style rule for anything written here. The write
    # tools' schemas say the same thing (FactorinLibrary::MarkdownStyle); it
    # is said again at initialize because a client that reads instructions
    # has it in context before the first write, and one that ignores them
    # still gets it from the schema.
    def mcp_instructions
      [mcp_shelf_intro, FactorinLibrary::LibraryAccess::ON_DEMAND_HINT, *mcp_hints,
        FactorinLibrary::MarkdownStyle::PROSE_HINT].join(" ")
    end

    def mcp_hints = []

    def mcp_shelf_intro
      name = FactorinLibrary::Brand::NAME
      shelf = mcp_reachable.lines
      if shelf.one?
        "You are connected to the user's #{name} library, #{shelf.first}. " \
        "Every tool here operates on it, so no call needs to name a library."
      else
        "You are connected to #{name}. The user can reach #{shelf.size} libraries; " \
        "name one by its slug in a tool's `library` argument when the call does not already carry an id:\n" +
          shelf.map { |line| "- #{line}" }.join("\n") + "\n" \
          "factorin_search spans all of them unless narrowed. factorin_list_libraries refreshes this list."
      end
    end

    # The Origin a browser sends, checked as the MCP transport asks: a page on
    # another site must not reach a server the person can reach (DNS
    # rebinding). A request without one is not a browser's. The endpoint's own
    # origin is always allowed, and a host allows others
    # (FactorinLibrary.config.mcp_allowed_origins).
    def mcp_origin_allowed?
      origin = request.headers["Origin"].presence
      return true unless origin

      allowed = FactorinLibrary.config.mcp_allowed_origins
      allowed == :any || origin == request.base_url || Array(allowed).include?(origin)
    end

    # The tool call's name and the grant it needs, when the credential lacks
    # it; nil for anything else. Refused at the door rather than inside the
    # tool, where it would reach the AI app as a bare "Internal error".
    def mcp_missing_scope(body)
      parsed = JSON.parse(body)
      return unless parsed.is_a?(Hash) && parsed["method"] == "tools/call"

      # A malformed envelope (params not an object) is the protocol handler's
      # to answer as invalid params, not this check's to crash on.
      params = parsed["params"]
      return unless params.is_a?(Hash)

      tool = mcp_tools.find { it.tool_name == params["name"] } or return
      scope = tool.required_scope
      return if scope.nil? || mcp_credential.can?(scope)

      {tool_name: tool.tool_name, scope: scope}
    rescue JSON::ParserError
      nil
    end

    # ── Refusals ────────────────────────────────────────────────────────────
    #
    # Each is one the client can act on: 403 for a page on another site, 401
    # for a missing or dead secret, 403 with the grant it lacks for a call the
    # credential may not make. Everything else — a library the person cannot
    # reach, one closed to writes — is answered per tool call as text the model
    # can act on.

    def refuse_mcp_origin
      render json: {error: "forbidden", error_description: "This origin may not call this server."},
        status: :forbidden
    end

    def refuse_mcp_unauthenticated
      response.set_header("WWW-Authenticate", %(Bearer realm="#{FactorinLibrary::Brand::NAME}", error="invalid_token"))
      render json: {error: "unauthorized", error_description: "An access token is required."},
        status: :unauthorized
    end

    def refuse_mcp_insufficient_scope(missing)
      description = "This token is not granted #{missing[:scope]}, which #{missing[:tool_name]} needs."
      response.set_header("WWW-Authenticate",
        %(Bearer realm="#{FactorinLibrary::Brand::NAME}", error="insufficient_scope", ) +
        %(error_description="#{description}", ) +
        %(scope="#{FactorinLibrary::ToolRegistry.scopes_for(mcp_tools).join(" ")}"))
      render json: {error: "insufficient_scope", error_description: description}, status: :forbidden
    end
  end
end
