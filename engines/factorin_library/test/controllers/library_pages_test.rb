# frozen_string_literal: true

require "test_helper"

# Every page that shows something in a library, as each host serves it: the
# library's own page, each kind's list, a folder, a note, a prompt, an
# attachment, a skill and a file in it, a note on a page of its own, and a
# version's diff. A member reads every one; a custom member reads what a grant
# covers and gets a 404 outside it, the answer a stranger gets; a visitor is
# sent to sign in.
class LibraryPagesTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Reading room", owner: @admin)
    @folder = create_folder!(library: @library, name: "Shelf")
    @note = create_note!(library: @library, folder: @folder, name: "Plan.md", body: "# Plan\n\nRead [the brief](Brief.md).")
    @prompt = create_prompt!(library: @library, name: "Summarize.md", body: "Summarize the shelf.")
    @attachment = create_attachment!(library: @library, folder: @folder)
    @skill = create_skill!(library: @library, name: "tidy-notes", description: "Tidies notes")
  end

  def page(node, **) = LibraryPathBuilder.page_path(node, library: @library.slug, **)

  test "a member reads the library's own page, with a section per kind" do
    sign_in @admin
    get library_root_path(@library.slug)

    assert_response :success
    assert_select "h1", text: "Reading room"
    %w[Attachments Notes Prompts Skills].each do |title|
      assert_select "section", text: /#{title}/
    end
    assert_select "a[href=?]", page(@prompt)
  end

  test "a member reads each kind's list" do
    sign_in @admin

    {"note" => @note, "prompt" => @prompt, "attachment" => @attachment}.each do |kind, record|
      get library_root_path(@library.slug, kind: kind)
      assert_response :success, "the #{kind} list"
      assert_select "a[href=?]", page(record)
    end

    get library_root_path(@library.slug, kind: "skill")
    assert_response :success
    assert_select "*", text: /tidy-notes/
  end

  test "a member reads a folder's page" do
    sign_in @admin
    get page(@folder)

    assert_response :success
    assert_select "[data-path-bar]", text: /Shelf\//
    assert_select "h1", text: "Shelf"
  end

  test "a member reads a note's, a prompt's and an attachment's page" do
    sign_in @admin

    get page(@note)
    assert_response :success
    assert_select "[data-path-bar]", text: /Shelf\/Plan\.md/
    assert_select "textarea", text: /Read \[the brief\]/

    get page(@prompt)
    assert_response :success
    assert_select "[data-path-bar]", text: /Summarize\.md/

    get page(@attachment)
    assert_response :success
    assert_select "[data-path-bar]", text: /diagram\.png/
    assert_select "img[alt=?]", "diagram.png"
  end

  test "a member reads a skill's page and a file in it" do
    sign_in @admin

    get page(@skill)
    assert_response :success
    assert_select "[data-path-bar]", text: /tidy-notes\//

    get page("#{@skill.path}/#{SkillMd::FILENAME}")
    assert_response :success
    assert_select "[data-path-bar]", text: /tidy-notes\/SKILL\.md/
  end

  test "a member reads a note on a page of its own, and its history's diff" do
    sign_in @admin

    get page(@note, mode: :read)
    assert_response :success
    assert_select "article h1", text: "Plan.md"

    version = @note.item.content_versions.order(:version_number).last
    get library_diff_content_item_version_path(library_slug: @library.slug,
      content_item_id: @note.item.id, version_number: version.version_number)
    assert_response :success
    assert response.parsed_body.key?("diff")
  end

  test "a custom member reads what a grant covers and nothing outside it" do
    reader = create_user!("reader")
    grant!(reader, @folder)
    sign_in reader

    get page(@note)
    assert_response :success

    get page(@prompt)
    assert_response :not_found
  end

  test "somebody outside the library gets a 404 for every page in it" do
    stranger = create_user!("stranger")
    create_library!(name: "Elsewhere", owner: stranger)
    sign_in stranger

    get library_root_path(@library.slug)
    assert_response :not_found

    get page(@note)
    assert_response :not_found
  end

  test "a visitor is sent to sign in" do
    get page(@note)

    assert_response :redirect
    assert_equal sign_in_page_path, URI(response.location).path
  end
end
