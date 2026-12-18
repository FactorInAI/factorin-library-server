# frozen_string_literal: true

module Mcp
  # What the MCP server says about itself, in every channel the protocol
  # gives us.
  #
  # `serverInfo` in the `initialize` result (MCP 2025-11-25, SEP-973) carries a
  # title, a description, icons and a website URL, and the newer clients — VS
  # Code, Cursor, Claude Desktop, Inspector — render the icon from there. It is
  # the one place our logo can arrive without a platform review: the claude.ai
  # Connectors directory and the ChatGPT app catalog each want a submission,
  # and neither is something we control. This costs nothing and no vendor can
  # withhold it.
  #
  # Every endpoint a host serves reads from here (Mcp::Serving), so a client
  # sees one name and one mark whichever way it arrived.
  #
  # WHAT ACTUALLY REACHES A CLIENT DEPENDS ON THE VERSION IT NEGOTIATES. The
  # gem drops from `serverInfo` whatever the negotiated handshake version
  # predates (MCP::Server#init), so this block is not all-or-nothing:
  #
  #   2025-11-25   name, title, version, websiteUrl, description, icons
  #   2025-06-18   name, title, version, websiteUrl
  #   2025-03-26   name, version
  #
  # So on 2025-06-18 — which is what a client sends until it moves up — the
  # icon and the description do NOT arrive here, and there is no server-side
  # way to make them: the client's requested version wins the negotiation, a
  # configured `protocol_version` is only a counter-offer for a version the
  # gem does not know, and forcing the keys back in afterwards would be
  # sending fields the negotiated version does not define.
  #
  # It does not need one. `tools/list` is NOT version-gated, and every tool
  # carries these same icons (FactorinLibrary::Tool.icons_value) — which is
  # also the surface that matters more, since a client that lists tools
  # individually shows an icon per tool rather than per server. The mark lands
  # either way; the serverInfo half lights up on its own for a client that
  # negotiates 2025-11-25.
  module ServerBranding
    # The engine's public files (engines/factorin_library/public), which every
    # host serves, at the host the engine is told serves them
    # (FactorinLibrary.config.icon_host). SVG first: a client that
    # can render it gets a mark crisp at any size; the raster sizes are for
    # the ones that cannot, and the MCP spec asks that `sizes` be stated so a
    # client can pick without fetching. A host that names no icon host serves
    # no icons, rather than icons at an address that serves none.
    #
    # Absolute URLs: an endpoint may answer on a host that is not the one
    # serving these files, and a relative path would resolve against an origin
    # that serves no icon at all.
    #
    # The spec allows a `data:` URI in `src` instead, which would spare the
    # client a fetch. It is the wrong trade here: every tool carries these same
    # icons (FactorinLibrary::Tool.icons_value), so inlining the SVG would add
    # ~46 KiB to every tools/list — 2.8 KB of base64 seventeen times over, in a
    # payload a host commonly puts in front of a model. A URL is ~30 bytes and
    # the client caches the fetch.
    #
    # `sizes` is `string[]` in the schema and a strict client refuses a bare
    # string, so each is wrapped even when it is the single word "any".
    def self.icons
      return if FactorinLibrary.config.icon_host.blank?

      [
        icon("icon.svg", "image/svg+xml", "any"),
        icon("web-app-manifest-192x192.png", "image/png", "192x192"),
        icon("web-app-manifest-512x512.png", "image/png", "512x512")
      ]
    end

    # The source of the code answering, at its commit, unless the host names
    # a site of its own (FactorinLibrary::Configuration#mcp_website_url): a
    # person who reaches the server only through an AI app is offered its
    # source too (AGPL section 13).
    def self.website_url = FactorinLibrary.config.mcp_website_url

    # Shown beside the name in a client's server list. The brand in subject
    # position, the library unqualified — see the four registers. A directory
    # listing passes the name without the environment.
    def self.description(name: FactorinLibrary::Brand::NAME)
      "#{name} keeps the user's library — notes, prompts, skills and files — " \
        "searchable and writable from any AI app."
    end

    # The keyword arguments MCP::Server.new takes for the `serverInfo` block,
    # so an endpoint splats these and adds only what differs between them.
    # Icons are left out where there are none.
    def self.server_info
      {
        name: FactorinLibrary::Brand::MCP_SERVER_NAME,
        title: FactorinLibrary::Brand::NAME,
        description: description,
        icons: icons,
        website_url: website_url
      }.compact
    end

    def self.icon(file, mime_type, size)
      MCP::Icon.new(src: "https://#{FactorinLibrary.config.icon_host}/#{file}", mime_type: mime_type, sizes: [size])
    end
    private_class_method :icon
  end
end
