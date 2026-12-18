# A person's access tokens, which connect an AI app to this server over MCP:
# issued with a name, what it may do and how long it lasts, shown once with the
# server's MCP address, and revoked here. The command line does the same for
# an administrator (library_server:token, :tokens, :revoke).
class AccessTokensController < FactorinLibrary::ApplicationController
  ACCESS = {
    "write" => AccessToken.available_scopes,
    "read" => AccessToken.available_scopes.grep(/:read\z/)
  }.freeze

  LIFETIMES = {"30" => 30.days, "90" => 90.days, "365" => 365.days, "never" => nil}.freeze

  before_action :set_tokens

  # GET /settings/tokens
  def index
  end

  # POST /settings/tokens
  def create
    name = params[:name].to_s.strip.presence || t(".default_name")
    scopes = ACCESS.fetch(params[:access].to_s, ACCESS["write"])
    lifetime = LIFETIMES.fetch(params[:lifetime].to_s, AccessToken::DEFAULT_LIFETIME)
    @issued, @secret = AccessToken.issue!(user: current_user, name: name, scopes: scopes, lifetime: lifetime)
    set_tokens
    render :index, status: :created
  end

  # DELETE /settings/tokens/:id
  def destroy
    current_user.access_tokens.find(params[:id]).revoke!
    redirect_to access_tokens_path, notice: t(".revoked"), status: :see_other
  end

  private

  def set_tokens
    @tokens = current_user.access_tokens.order(created_at: :desc)
  end
end
