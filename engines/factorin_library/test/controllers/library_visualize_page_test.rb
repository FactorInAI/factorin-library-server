# frozen_string_literal: true

require "test_helper"

# The library drawn as one picture (LibraryRootController#visualize, at
# ?mode=visualize): a whole-library member's, and a 404 for anyone else.
class LibraryVisualizePageTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Plate Orchard", owner: @owner)
    @folder = create_folder!(library: @library, name: "Field notes")
    @first = create_note!(library: @library, folder: @folder, name: "Moths.md", body: "See [[Ferns]].")
    @second = create_note!(library: @library, folder: @folder, name: "Ferns.md", body: "Back to [[Moths]].")
  end

  test "a whole-library member sees the plate and its stats, and nothing names a file" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    sign_in viewer

    get library_root_path(@library.slug, mode: :visualize)

    assert_response :success
    assert_select "h1", text: /Visualize/
    assert_select "[data-controller='library-plate'] canvas[data-library-plate-target='canvas'][role='img']"
    assert_select "input[type='checkbox'][name='plate[names]'][checked]", 1, "folder names are on until turned off"
    assert_select "input[type='checkbox'][name='plate[credit]'][checked]", 1, "the plate is signed until that is turned off"
    assert_select "input[type='checkbox'][value='files'][checked]", 1, "the plate carries files, folders and links until the person picks others"
    assert_select "input[type='checkbox'][value='links'][checked] + span", text: /2\s*links/
    assert_select "input[type='checkbox'][value='linked']:not([checked])", 1

    data = css_select("[data-controller='library-plate']").first["data-library-plate-plate-value"]
    plate = JSON.parse(data)
    assert_equal 1, plate["number"]
    assert_equal %w[folders files links], plate["stats"].select { it["on"] }.map { it["key"] }
    assert_equal 2, plate["plain"]["dots"].size
    assert_equal 1, plate["plain"]["links"].size, "one link a pair, whichever way it runs"
    assert(plate["plain"]["slices"].all? { it["label"].nil? }, "the plain layout, for names turned off, names nothing")
    assert_equal ["Field notes"], plate["named"]["slices"].filter_map { it.dig("label", "text") }
    assert_not_includes data, "Moths"
    assert_not_includes data, "Ferns"
  end

  test "a custom member is refused the plate" do
    person = create_user!("custom")
    grant!(person, @folder)
    sign_in person

    get library_root_path(@library.slug, mode: :visualize)
    assert_response :not_found
  end

  test "somebody outside the library is refused, and another library's plate is not theirs" do
    stranger = create_user!("stranger")
    create_library!(name: "Elsewhere", owner: stranger)
    sign_in stranger

    get library_root_path(@library.slug, mode: :visualize)
    assert_response :not_found
  end
end
