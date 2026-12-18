# frozen_string_literal: true

require "test_helper"

# A renamed library's old address sends a member to the same page under the
# new one, and is missing to anyone else, as any slug they cannot reach is.
class LibrarySlugRedirectsTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Orchard", owner: @owner)
    @library.update!(slug: "orchard")
    @note = create_note!(library: @library, name: "Plan.md", body: "# Plan")
    @library.update!(slug: "grove")
  end

  test "a member reading a page at the old slug is sent to it at the new one" do
    sign_in @owner

    get "/orchard/Plan.md"
    assert_response :moved_permanently
    assert_redirected_to "/grove/Plan.md"

    get "/ORCHARD?kind=note"
    assert_redirected_to "/grove?kind=note"

    get "/libraries/orchard/members"
    assert_redirected_to "/libraries/grove/members"
  end

  # The route decodes the slug, and the path does not: the redirect replaces
  # the segment as it was sent, or it would point back at itself.
  test "an escaped old slug is sent on, and the rest of the path keeps its escapes" do
    sign_in @owner

    get "/or%63hard/Plan.md"
    assert_response :moved_permanently
    assert_redirected_to "/grove/Plan.md"

    get "/libraries/%4Frchard/members?tab=all"
    assert_redirected_to "/libraries/grove/members?tab=all"

    create_folder!(library: @library, name: "Q3 notes")
    get "/Orch%61rd/Q3%20notes"
    assert_redirected_to "/grove/Q3%20notes"
  end

  test "renaming from the settings page leaves the old address working" do
    sign_in @owner

    patch library_settings_path("grove"), params: {library: {name: "Orchard", slug: "meadow"}}
    get "/grove/Plan.md"
    assert_redirected_to "/meadow/Plan.md"
  end

  test "a stranger gets the 404 an unknown slug gets" do
    sign_in create_user!("stranger")

    get "/orchard/Plan.md"
    assert_response :not_found
  end

  test "only a read is redirected" do
    sign_in @owner

    delete "/orchard/Plan.md"
    assert_response :not_found
  end
end
