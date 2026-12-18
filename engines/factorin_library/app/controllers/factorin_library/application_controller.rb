# frozen_string_literal: true

module FactorinLibrary
  # The base of every page the engine serves. It inherits from the host's
  # controller (FactorinLibrary.config.parent_controller), which owns the
  # session: the engine asks it who is signed in (`current_user`,
  # `authenticated?`) and to send a visitor who is not to sign in
  # (`request_authentication`), and keeps no session of its own. What a
  # library page is, it takes from FactorinLibrary::Controller, which a host
  # whose own controllers still serve library pages includes in its base too.
  #
  # Its pages draw the engine's layout (layouts/factorin_library/application),
  # unless the host names its own through the load hook.
  class ApplicationController < FactorinLibrary.parent_controller
    include FactorinLibrary::Controller

    # The engine's refusal on its own pages, the 404, over whatever a host's
    # base answers the same guard with.
    private def ensure_can_administer
      ensure_library_admin
    end

    ActiveSupport.run_load_hooks(:factorin_library_application_controller, self)
  end
end
