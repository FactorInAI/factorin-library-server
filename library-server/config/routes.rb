Rails.application.routes.draw do
  # The health check the proxy deploys by (config/deploy.yml): 200 once the
  # application has booted.
  get "/up", to: "rails/health#show", as: :rails_health_check

  # The library's pages, in the engine's layout: "/" is the library a
  # signed-in person opens. Signing in and out are this server's
  # (SessionsController), routed by the names the engine's header links to:
  # `login`, the sign-in page, and `session`, which a DELETE signs out of.
  root "home#show"
  get "/login", to: "sessions#new", as: :login
  resource :session, only: %i[create destroy]
  # Signing up, from an invitation's page (the engine's InvitationsController
  # links here as `signup`, with the invitation's token), and making a
  # library, where "/" sends somebody who reaches none. /libraries is the
  # engine's reserved segment, where its people and settings pages are too.
  get "/signup", to: "registrations#new", as: :signup
  post "/signup", to: "registrations#create"
  resources :libraries, only: %i[new create]

  # The first-run page, while the server has no login (FirstRunsController);
  # resetting a forgotten password (PasswordsController); a person's access
  # tokens, and the server's settings for its admin.
  resource :first_run, only: %i[show create]
  resources :passwords, param: :token, only: %i[new create edit update]
  scope "/settings" do
    resources :access_tokens, path: "tokens", only: %i[index create destroy]
    resource :server, only: :show
  end

  # The library's MCP endpoint (McpController). Stateless Streamable HTTP:
  # POST carries one JSON-RPC request, and GET and DELETE, which would open a
  # stream or end a session, answer 405.
  post "/mcp", to: "mcp#handle", as: :mcp
  match "/mcp", to: "mcp#method_not_allowed", via: %i[get delete]

  # A disk's upload and download URLs (StorageTransfersController), what
  # FactorinLibrary.config.disk_transfer_url points at: a file too large for a tool
  # call goes up and comes down here by a signed URL.
  put "/storage/:token", to: "storage_transfers#update", as: :storage_upload
  get "/storage/:token", to: "storage_transfers#show", as: :storage_download

  # The library's pages, /:library_slug and every path under it, the engine's
  # (FactorinLibrary::Routes), with its people, invitations and settings
  # under /libraries/:library_slug and an invitation's page under
  # /invitations. Last, since its glob claims every path under a
  # library's slug. No constraint: every page is the engine's and asks for a
  # session itself (Authentication), so one scope serves a member and sends
  # anyone else to sign in.
  factorin_library_routes
end
