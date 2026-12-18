# What this host answers the library core (FactorinLibrary.config). The rest
# of the core's settings keep their defaults: no integrations, the mirror
# token from the environment, attachments where FACTORIN_STORAGE says.

# A bearer secret is one of this server's access tokens, and a grant one of
# the scopes it configures (config.api_token_scopes), in that order. Each
# block looks AccessToken up when it is asked, so a reload is picked up.
FactorinLibrary.config.authenticate_bearer = ->(secret) { AccessToken.authenticate(secret) }
FactorinLibrary.config.api_token_scopes = -> { AccessToken.available_scopes }

# The name this server is reached at, which a page's URL prints:
# LIBRARY_SERVER_HOST, or none. Its MCP server advertises the engine's icons
# there, which this server serves like every host; with no host it
# advertises none.
FactorinLibrary.config.app_host = ENV["LIBRARY_SERVER_HOST"].presence
FactorinLibrary.config.icon_host = FactorinLibrary.config.app_host

# Where this server serves a disk's transfers (config/routes.rb), so a file
# too large for a tool call goes up and comes down by URL:
# FACTORIN_DISK_TRANSFER_URL, else /storage on LIBRARY_SERVER_HOST, else none.
FactorinLibrary.config.disk_transfer_url ||= ("#{LibraryServer.ssl? ? "https" : "http"}://#{FactorinLibrary.config.app_host}/storage" if FactorinLibrary.config.app_host)

# The first segments this server serves besides a library's own
# (config/routes.rb) that the core does not already reserve: signing in, up
# and out, the first-run page, resetting a password, a person's settings, and
# the stream the library's tree is kept current over (Action Cable's /cable).
# A test holds every route to this.
FactorinLibrary.config.reserved_slugs = %w[login session signup cable first_run passwords settings].freeze

# Whether this server sends email: only with SMTP_ADDRESS set (LibraryServer.mail?).
# Without it an invitation is made and its link handed over from People.
FactorinLibrary.config.sends_mail = -> { LibraryServer.mail? }
