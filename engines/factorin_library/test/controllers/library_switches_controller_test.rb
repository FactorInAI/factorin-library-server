# frozen_string_literal: true

require "test_helper"

# Switching libraries (LibrarySwitchesController): the library becomes the one
# "/" opens, for any member of it, a custom member's included, and nobody
# else switches to a library they are not in.
class LibrarySwitchesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @person = create_user!("person")
    @first = create_library!(name: "First", owner: @person)
    @owner = create_user!("owner")
    @second = create_library!(name: "Second", owner: @owner)
  end

  test "a member switches and lands in the library, and / opens it after" do
    add_member!(@second, @person, role: "viewer")
    sign_in @person

    post library_switch_path(@second.slug)
    assert_redirected_to library_root_path(@second.slug)

    get layout_page_path(@first)
    assert_select "[data-library-switcher] [data-library-switch=?]", @second.slug
  end

  test "it goes back where return_to says, on this host only" do
    add_member!(@second, @person)
    sign_in @person

    post library_switch_path(@second.slug, return_to: library_members_path(@second.slug))
    assert_redirected_to library_members_path(@second.slug)

    post library_switch_path(@second.slug, return_to: "https://elsewhere.example.com/")
    assert_redirected_to library_root_path(@second.slug)
  end

  test "a custom member switches to the library their folders are in" do
    grant!(@person, create_folder!(library: @second, name: "Shared"))
    sign_in @person

    post library_switch_path(@second.slug)
    assert_redirected_to library_root_path(@second.slug)
  end

  test "nobody switches to a library they are not in" do
    sign_in @person

    post library_switch_path(@second.slug)
    assert_response :not_found
  end
end
