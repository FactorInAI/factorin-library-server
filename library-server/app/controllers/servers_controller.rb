# The server's settings as it is running, for its admin: what each part of
# its configuration is set to and what changes it. Configuration is the
# environment's (README, "Configuration"), so this page reads it and writes
# nothing.
class ServersController < FactorinLibrary::ApplicationController
  before_action { head :not_found unless current_user.admin? }

  # GET /settings/server
  def show
    @settings = ServerSettings.new(request: request)
  end
end
