require "test_helper"

# What anyone reaches without signing in: "/" is the sign-in page itself, and
# the engine's icons and web app manifest are served to anyone, ahead of the
# routes, so a deployment can be identified from outside. A server with a
# login: one with none sends "/" to its first-run page (FirstRunTest).
class FrontDoorTest < ActionDispatch::IntegrationTest
  setup { create_login!(email: email_for("someone")) }

  test "/ is the sign-in page for a visitor, with no redirect" do
    get root_path
    assert_response :success
    assert_select "form[action='#{session_path}'] input[type=password]"
    assert_select "head link[rel=icon][href='/favicon.ico']"
    assert_select "head link[rel=icon][href='/icon.svg']"
    assert_select "head link[rel=icon][href='/favicon-96x96.png']"
    assert_select "head link[rel=apple-touch-icon][href='/apple-touch-icon.png']"
    assert_select "head link[rel=manifest][href='/site.webmanifest']"
  end

  test "the icons and the manifest are served without a session" do
    {
      "/favicon.ico" => "image/vnd.microsoft.icon",
      "/icon.svg" => "image/svg+xml",
      "/favicon-96x96.png" => "image/png",
      "/apple-touch-icon.png" => "image/png",
      "/web-app-manifest-192x192.png" => "image/png",
      "/web-app-manifest-512x512.png" => "image/png"
    }.each do |path, type|
      get path
      assert_response :success, path
      assert_equal type, response.media_type, path
    end

    get "/site.webmanifest"
    assert_response :success
    manifest = JSON.parse(response.body)
    assert_equal manifest["short_name"], manifest["name"]
    assert_equal %w[/web-app-manifest-192x192.png /web-app-manifest-512x512.png], manifest["icons"].map { it["src"] }
  end

  # AGPL sections 13 and 5(d): every page offers the source of the code
  # drawing it, at the commit running, under its legal notices, the visitor's
  # sign-in page included.
  test "every page links to the source under its legal notices" do
    get root_path
    assert_select "header button[data-legal-notices-button]", text: "Source"
    assert_select "header [data-legal-notices]", text: /Junket Holdings.*NO WARRANTY/m
    assert_select "header a[data-source-link][href=?]", FactorinLibrary.source_link
    assert_select "meta[name=generator][content=?]", "FactorIn library server"

    user = create_user!("reader")
    library = create_library!(name: "Sourced", owner: user)
    sign_in user
    get library_root_path(library.slug)
    assert_select "header a[data-source-link][href=?]", FactorinLibrary.source_link
  end
end
