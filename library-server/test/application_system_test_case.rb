require "test_helper"
require "factorin_library/chrome_storage_reset"

# A browser over this server, for what a request test cannot see: whether the
# page's scripts load, which only a browser running the import map finds out.
# Headless Chrome, served on this machine, so the suite stays offline.
#
# NoOutbound guards Ruby's sockets, not Chrome's, so the browser gets its own:
# every host name but this machine's resolves to nothing, and a page that asks
# another host for a script, a stylesheet, a font or a module fails to load it.
# The performance log records every request the page made, refused or not,
# which is what `requested_urls` reads.
class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: ENV.fetch("DRIVER", :headless_chrome).to_sym, screen_size: [1400, 1000] do |options|
    options.add_argument("--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1")
    options.add_option("goog:loggingPrefs", {performance: "ALL"})
  end

  # Every URL the page has requested since the last call: Chrome drains the
  # log as it is read.
  def requested_urls
    page.driver.browser.logs.get(:performance).filter_map do |entry|
      message = JSON.parse(entry.message)["message"]
      message.dig("params", "request", "url") if message["method"] == "Network.requestWillBeSent"
    end
  end

  # Signs `user` in through the sign-in page, as a person would.
  def sign_in_through_the_page(user)
    password = SecureRandom.hex(16)
    user.update!(password: password)
    visit login_path
    fill_in "Email", with: user.email
    fill_in "Password", with: password
    # The header carries a Log in link for a visitor too; submit the form.
    within("form[action='#{session_path}']") { click_on "Log in" }
    assert_no_current_path login_path
  end
end
