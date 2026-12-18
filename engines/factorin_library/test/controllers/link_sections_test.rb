# frozen_string_literal: true

require "test_helper"

# "Linked from" on a file's page and the broken links on a folder's, each cut
# to what the viewer reaches.
class LinkSectionsTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("linker")
    @library = create_library!(name: "Linked pages", owner: @admin)
    @notes = create_folder!(library: @library, name: "Notes")
    @plan = create_note!(library: @library, folder: @notes, name: "Plan.md", body: "See [[Nowhere]]", user: @admin).content_item
    create_note!(library: @library, folder: @notes, name: "Ideas.md", body: "[[Plan]]", user: @admin)
    create_note!(library: @library, name: "Index.md", body: "[plan](Notes/Plan.md)", user: @admin)
  end

  def page(node) = library_item_url(@library.slug, node.path)

  test "a file's page lists what links to it" do
    sign_in @admin

    get page(@plan)

    assert_response :success
    assert_includes response.body, "Linked from"
    assert_includes response.body, "Notes/Ideas.md"
    assert_includes response.body, "Index.md"
  end

  test "a custom member sees only the links from files they reach" do
    person = create_user!("custom")
    grant!(person, @notes)
    sign_in person

    get page(@plan)

    assert_response :success
    assert_includes response.body, "Notes/Ideas.md"
    refute_match(%r{>\s*Index\.md\s*<}, response.body)
  end

  test "a folder's page lists the broken links under it" do
    sign_in @admin

    get page(@notes)

    assert_response :success
    assert_includes response.body, "Broken links"
    assert_includes response.body, "Nowhere"
  end

  test "a link to a file the viewer does not reach is broken to them, as one to nothing is" do
    private_folder = create_folder!(library: @library, name: "Private")
    create_note!(library: @library, folder: private_folder, name: "Secret.md", body: "x", user: @admin)
    create_note!(library: @library, folder: @notes, name: "Probe.md", body: "[a](/Private/Secret.md) [b](/Private/Missing.md)", user: @admin)
    person = create_user!("custom")
    grant!(person, @notes, role: "editor")
    sign_in person

    get page(@notes)

    assert_response :success
    assert_includes response.body, "/Private/Secret.md"
    assert_includes response.body, "/Private/Missing.md"
  end

  test "a file linking here twice is listed once" do
    create_note!(library: @library, name: "Twice.md", body: "[[Plan]] and [plan](Notes/Plan.md)", user: @admin)
    sign_in @admin

    get page(@plan)

    linked_from = response.body[%r{Linked from.*?</ul>}m]
    rows = linked_from.scan(%r{<li.*?</li>}m)
    assert_equal 3, rows.size, "Twice.md, Ideas.md and Index.md, once each"
    assert_equal 1, rows.count { |row| row.include?("Twice.md") }
  end
end
