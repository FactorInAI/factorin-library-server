# frozen_string_literal: true

require "test_helper"

# The engine's frame (layouts/factorin_library/application), as each host
# draws it on one of its pages (TestHost#layout_page_path): signed in, the
# mark, the library's name and a session menu with Sign out; signed out, the
# host's sign-in page.
module FactorinLibrary
  class LayoutTest < ActionDispatch::IntegrationTest
    setup do
      @reader = create_user!("reader")
      @library = create_library!(name: "Field notes", owner: @reader)
    end

    test "a signed-in member gets the header, the session menu and the messages region" do
      sign_in @reader
      get layout_page_path(@library)

      assert_response :success
      assert_select "html head title"
      assert_select "head meta[name=viewport]", count: 1
      assert_select "body[data-controller~=theme]"
      assert_select "header" do
        # The still mark, or what the host draws in its place (#mark).
        assert_select "a[title=?] > :not(.sr-only)", FactorinLibrary::Brand::NAME
        assert_select "*", text: /Field notes/
        assert_select "button[aria-label=?][aria-expanded=false]", I18n.t("factorin_library.header.session_menu")
        assert_select "[data-session-menu] form[action=?] button", session_path, text: I18n.t("factorin_library.header.sign_out")
      end
      assert_select "#toasts[data-controller=toasts]"
    end

    test "a visitor is sent to sign in" do
      get layout_page_path(@library)

      assert_response :redirect
      assert_equal sign_in_page_path, URI(response.location).path
    end
  end
end
