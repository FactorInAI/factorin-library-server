require "test_helper"

# The Server page (ServersController): the admin reads how the server is
# configured; anyone else is not shown it, or a link to it.
class ServerPageTest < ActionDispatch::IntegrationTest
  test "the admin reads each setting and the variable that sets it" do
    admin = create_user!("admin").tap { it.update!(admin: true) }
    sign_in admin

    get server_path
    assert_response :success
    assert_select "[data-setting=mail]", text: /SMTP_ADDRESS/
    assert_select "[data-setting=storage]", text: /FACTORIN_STORAGE/
    assert_select "[data-setting=mcp]", text: %r{/mcp}
  end

  test "anyone else is not shown it" do
    create_user!("first")
    person = create_user!("person")
    refute person.admin?
    sign_in person

    get server_path
    assert_response :not_found
  end

  test "the session menu links to access tokens, and to the server for its admin" do
    first = create_user!("first")
    library = create_library!(name: "Menus", owner: first)
    sign_in first
    get library_root_path(library.slug)
    assert_select "[data-session-menu] a[href=?]", access_tokens_path
    assert_select "[data-session-menu] a[href=?]", server_path

    other = create_user!("other")
    library.library_memberships.create!(user: other, role: "member")
    sign_in other
    get library_root_path(library.slug)
    assert_select "[data-session-menu] a[href=?]", access_tokens_path
    assert_select "[data-session-menu] a[href=?]", server_path, count: 0
  end
end
