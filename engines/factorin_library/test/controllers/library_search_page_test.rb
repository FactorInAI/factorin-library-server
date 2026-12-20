# frozen_string_literal: true

require "test_helper"

# The library searched (LibraryRootController#search, at ?mode=search): the
# search factorin_search runs, for a person, with a kind as its filter. The
# pickers ask the same address for a kind's search as JSON and are answered by
# that kind's controller.
class LibrarySearchPageTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Searched Orchard", owner: @owner)
  end

  def results = css_select("ul[role=list] li")

  def result_paths = results.map { it.css("a span.truncate").text }

  test "words find files by what is in them, best first, with the lines that matched" do
    create_note!(library: @library, name: "Garden.md", body: "Plant tomatoes in May.\nWater the tomatoes daily.")
    create_note!(library: @library, name: "Kitchen.md", body: "Nothing about it here.")
    sign_in @owner
    get library_root_path(@library.slug, mode: :search, q: "tomatoes")

    assert_response :success
    assert_equal ["Garden.md"], result_paths
    assert_includes results.first.text, "Water the tomatoes daily."
    assert_select "input[name=q][value=tomatoes]"
  end

  test "a kind narrows the words, and keeps them" do
    create_note!(library: @library, name: "Garden.md", body: "tomatoes")
    create_prompt!(library: @library, name: "Triage.md", body: "tomatoes")
    sign_in @owner
    get library_root_path(@library.slug, mode: :search, q: "tomatoes", kind: "prompt")

    assert_equal ["Triage.md"], result_paths
    assert_select "nav a[aria-current=page]", text: "Prompts"
    assert_select "nav a[href=?]", library_root_path(@library.slug, mode: :search, q: "tomatoes"), text: "All"
    assert_select "input[type=hidden][name=kind][value=prompt]"
  end

  test "a kind with no words lists every file of that kind by name" do
    create_prompt!(library: @library, name: "Zeta.md")
    create_prompt!(library: @library, name: "Alpha.md")
    create_note!(library: @library, name: "Plan.md")
    sign_in @owner
    get library_root_path(@library.slug, mode: :search, kind: "prompt")

    assert_equal ["Alpha.md", "Zeta.md"], result_paths.reject { it.start_with?("Setup") }
    assert_not_includes result_paths, "Plan.md"
  end

  test "a skill is found as one, linked to its page, each line after its file" do
    skill = create_skill!(library: @library, name: "tomato-care", body: "Water the tomatoes daily.")
    create_note!(library: @library, folder: skill, name: "pests.md", body: "Tomatoes draw aphids.")
    sign_in @owner
    get library_root_path(@library.slug, mode: :search, q: "tomatoes")

    assert_equal ["tomato-care"], result_paths
    assert_select "ul[role=list] a[href=?]", LibraryPathBuilder.page_path(skill, library: @library)
    assert_includes results.first.text, "pests.md:1"
    assert_select "nav a", text: "Skills"

    get library_root_path(@library.slug, mode: :search, q: "tomatoes", kind: "note")
    assert_empty results
  end

  test "nothing asked shows the form and no results" do
    create_note!(library: @library, name: "Plan.md")
    sign_in @owner
    get library_root_path(@library.slug, mode: :search)

    assert_response :success
    assert_select "form[role=search] input[name=q]"
    assert_empty results
    assert_select "*", text: "No matches.", count: 0
  end

  test "a search that finds nothing says so" do
    sign_in @owner
    get library_root_path(@library.slug, mode: :search, q: "absent")

    assert_select "*", text: "No matches."
  end

  test "a custom member finds only what their grants reach" do
    granted = create_folder!(library: @library, name: "Shared")
    create_note!(library: @library, folder: granted, name: "Granted.md", body: "tomatoes")
    create_note!(library: @library, name: "Elsewhere.md", body: "tomatoes")
    person = create_user!("custom")
    grant!(person, granted)
    sign_in person
    get library_root_path(@library.slug, mode: :search, q: "tomatoes")

    assert_response :success
    assert_equal ["Shared/Granted.md"], result_paths
  end

  test "somebody who is not a member is told there is nothing here" do
    sign_in create_user!("stranger")
    get library_root_path(@library.slug, mode: :search, q: "anything")

    assert_response :not_found
  end

  test "a picker's search is the kind's, as JSON" do
    create_prompt!(library: @library, name: "Triage.md")
    sign_in @owner
    get library_root_path(@library.slug, mode: :search, kind: "prompt", q: "Tri"), as: :json

    assert_response :success
    assert_equal ["Triage.md"], response.parsed_body["prompts"].map { it["name"] }
  end

  test "the library's page offers search to every member" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    sign_in viewer
    get library_root_path(@library.slug)

    assert_select "h1 + div a[data-search-link][href=?]", library_root_path(@library.slug, mode: :search)
  end
end
