# The parent of the library engine's pages (FactorinLibrary.config
# .parent_controller, "ApplicationController" by default): this server's
# session and nothing else. What a library page is comes from the engine's
# base (FactorinLibrary::ApplicationController), which inherits this.
class ApplicationController < ActionController::Base
  include Authentication
end
