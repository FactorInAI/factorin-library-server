# frozen_string_literal: true

require "test_helper"

# The library's own page (LibraryRootController, at /:library_slug): a recap
# of each kind the library holds, five of each, newest first, with the way to
# the kind's whole list and to making one.
class LibraryRootControllerTest < ActionDispatch::IntegrationTest
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Root Orchard", owner: @owner)
  end

  # The badge is inside the heading, so the text is read with it stripped.
  #
  # Scoped to #library: `subhead-label` is the section heading everywhere, so
  # anything else on the page a host draws with one would otherwise count as
  # a section.
  def library_headings
    css_select("#library h2.subhead-label").map { |h2| h2.children.first.text.strip }
  end

  # Alphabetical, and the same order the tree's menu offers. There is no
  # better order for a list of kinds, and every other one has to be
  # remembered.
  test "sections are the library's kinds, alphabetical" do
    sign_in @owner
    get library_root_path(@library.slug)

    assert_response :success
    assert_equal ["Attachments", "Notes", "Prompts", "Skills"], library_headings
  end

  test "each section counts what the library holds and recaps the five most recent" do
    6.times { |i| travel_to(i.minutes.from_now) { create_note!(library: @library, name: "Note #{i}.md") } }
    create_prompt!(library: @library, name: "Triage.md")
    sign_in @owner
    get library_root_path(@library.slug)

    assert_response :success
    assert_select "#library h2.subhead-label", text: /\ANotes\s*6\z/
    assert_select "#library h2.subhead-label", text: /\APrompts\s*1\z/
    # Nothing to count says nothing, rather than "0".
    assert_select "#library h2.subhead-label", text: /\AAttachments\z/
    (1..5).each { |i| assert_includes response.body, "Note #{i}.md" }
    assert_not_includes response.body, "Note 0.md"
    assert_includes response.body, "Triage.md"
  end

  test "View all is offered for a kind that has any, and leads to the kind's list" do
    create_note!(library: @library, name: "Plan.md")
    sign_in @owner
    get library_root_path(@library.slug)

    assert_select "#library a[href=?]", library_root_path(@library.slug, kind: "note"), text: "View all"
    assert_select "#library a", text: "View all", count: 1
  end

  # An empty section can offer nothing else, and making one is why somebody
  # is on this page.
  test "a member whose role creates is offered Add for every kind" do
    sign_in @owner
    get library_root_path(@library.slug)

    assert_select "#library a", text: /\AAdd (attachment|note|prompt|skill)\z/, count: 4
    assert_select "#library a[href=?]", library_root_path(@library.slug, mode: :new, kind: "note"), text: "Add note"
  end

  test "a viewer reads the page and is offered no Add" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    create_note!(library: @library, name: "Plan.md")
    sign_in viewer
    get library_root_path(@library.slug)

    assert_response :success
    assert_includes response.body, "Plan.md"
    assert_select "#library a", text: /\AAdd /, count: 0
    assert_select "#library a", text: "View all", count: 1
  end

  # A custom member gets the same page over what their grants reach. Add is not
  # offered: the form it opens lands at the library root, which no grant
  # writes, so a custom member makes a thing from a granted folder's New menu.
  test "a custom member sees the page narrowed to what their grants reach" do
    granted = create_folder!(library: @library, name: "Shared")
    create_note!(library: @library, folder: granted, name: "Granted.md")
    create_note!(library: @library, name: "Elsewhere.md")
    person = create_user!("custom")
    grant!(person, granted, role: "editor")
    sign_in person
    get library_root_path(@library.slug)

    assert_response :success
    assert_includes response.body, "Granted.md"
    assert_not_includes response.body, "Elsewhere.md"
    assert_select "#library h2.subhead-label", text: /\ANotes\s*1\z/
    assert_select "#library a", text: /\AAdd /, count: 0

    get library_root_path(@library.slug, mode: :new, kind: "note")
    assert_response :not_found
  end

  test "a custom member with no grant reaches nothing on it" do
    create_note!(library: @library, name: "Elsewhere.md")
    person = create_user!("custom")
    add_member!(@library, person, role: "custom")
    sign_in person
    get library_root_path(@library.slug)

    assert_response :success
    assert_not_includes response.body, "Elsewhere.md"
  end

  # The recap is of the library's own files. What a mirror materialized is the
  # repository's, and the tree still draws it under the mirror.
  test "a mirror's files are neither recapped nor counted" do
    mirror = create_folder!(library: @library, name: "vendor-docs")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "main")
    NoteManager.create!(library: @library, user: @owner, folder: mirror, name: "Mirrored Guide.md",
      body: "x", from_git_sync: true)
    create_note!(library: @library, name: "Own.md")
    sign_in @owner
    get library_root_path(@library.slug)

    assert_response :success
    assert_not_includes response.body, "Mirrored Guide.md"
    assert_includes response.body, "Own.md"
    assert_select "#library h2.subhead-label", text: /\ANotes\s*1\z/
  end

  # The same icon the tree and the path bar draw for the file, at the head of
  # its row: a kind's page for a note, a blue folder for a skill.
  test "rows lead with the file's icon, and a skill's is a blue folder" do
    create_note!(library: @library, name: "Plan.md")
    create_skill!(library: @library, name: "triage-mail")
    sign_in @owner
    get library_root_path(@library.slug)

    assert_select "#library svg[data-icon='folder'].text-info", minimum: 1
    assert_includes response.body, "triage-mail"
  end

  # The library's own actions (edit it, export it) are the page's, so they
  # stand in its header beside the name, admins only.
  test "an admin edits and exports the library from the page header" do
    sign_in @owner
    get library_root_path(@library.slug)
    assert_response :success

    assert_select "h1 + div a[href='#{library_settings_path(@library.slug)}']", text: "Edit library"
    assert_select "h1 + div a[href='#{library_export_path(@library.slug)}']", text: "Export library ZIP"
    assert_select "h2", text: "Library settings", count: 0
    assert_equal ["Attachments", "Notes", "Prompts", "Skills"], library_headings
  end

  test "a member who is not an admin has neither" do
    member = create_user!("member")
    add_member!(@library, member, role: "member")
    sign_in member

    get library_root_path(@library.slug)
    assert_response :success
    assert_not_includes response.body, library_export_path(@library.slug)
    assert_not_includes response.body, library_settings_path(@library.slug)
  end

  # The kind's list is the same page for both, narrowed by the same scope.
  test "a custom member's notes index lists what they reach and nothing beside it" do
    granted = create_folder!(library: @library, name: "Shared")
    create_note!(library: @library, folder: granted, name: "Granted.md")
    create_note!(library: @library, name: "Elsewhere.md")
    person = create_user!("custom")
    grant!(person, granted)
    sign_in person
    # A kind is a filter on the library root, never a segment of its own:
    # "/slug/notes" is a folder called notes.
    get library_root_path(@library.slug, kind: "note")

    assert_response :success
    assert_includes response.body, "Granted.md"
    assert_not_includes response.body, "Elsewhere.md"
  end

  test "a custom member's sidebar is the granted subtree and nothing beside it" do
    granted = create_folder!(library: @library, name: "Shared")
    create_folder!(library: @library, name: "Private")
    person = create_user!("custom")
    grant!(person, granted)
    sign_in person
    get library_sidebar_nav_path(@library.slug)

    assert_response :success
    assert_includes response.body, "Shared"
    assert_not_includes response.body, "Private"
  end

  test "somebody who reaches nothing has no sidebar" do
    sign_in create_user!("stranger")
    get library_sidebar_nav_path(@library.slug)

    assert_response :not_found
  end

  # A mirrored skill is not a file: it is runnable and requirable, so the
  # recap keeps it where a mirror's notes and prompts are set aside.
  test "a mirror's skills are recapped" do
    skill = create_skill!(library: @library, name: "data-analysis")
    SkillIndex.find_by!(folder_id: skill.id).update_column(:source, "github")
    sign_in @owner

    get library_root_path(@library.slug)
    assert_response :success

    assert_includes response.body, "data-analysis"
  end

  # Nothing is public: a visitor is sent to sign in, and somebody signed in
  # who is not a member is told there is nothing here, as for a slug that
  # names no library at all.
  test "a visitor is sent to sign in" do
    get library_root_path(@library.slug)

    assert_response :redirect
    assert_equal sign_in_page_path, URI(response.location).path
  end

  test "a signed-in non-member gets a 404" do
    sign_in create_user!("stranger")
    get library_root_path(@library.slug)

    assert_response :not_found
  end

  test "a slug that names no library is a 404" do
    sign_in @owner
    get library_root_path("no-such-library-#{SecureRandom.hex(4)}")

    assert_response :not_found
  end
end
