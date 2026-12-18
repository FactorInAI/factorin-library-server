# frozen_string_literal: true

require "capybara"
require "capybara/selenium/driver"

module FactorinLibrary
  # For a host's system tests. Capybara's Chrome driver ends every reset! by
  # clearing storage with CDP Storage.clearDataForOrigin and origin "*", which
  # Chrome refuses as an invalid URL, erroring every system test in teardown.
  # This clears the app server's own origin instead, the one origin a test
  # writes to. Each host's ApplicationSystemTestCase requires it.
  module ChromeStorageReset
    def execute_cdp(cmd, **params)
      return super unless cmd == "Storage.clearDataForOrigin" && params[:origin] == "*"

      server = Capybara.current_session.server
      return unless server

      super(cmd, **params, origin: server.base_url)
    end
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(FactorinLibrary::ChromeStorageReset)
