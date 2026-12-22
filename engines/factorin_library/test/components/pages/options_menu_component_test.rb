# frozen_string_literal: true

require "test_helper"

# The Options menu on the page of anything the library holds. A host's own
# rows are the host's to test.
class Pages::OptionsMenuComponentTest < ViewComponent::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Options", owner: @owner)
    @prompt = create_prompt!(library: @library, name: "Example.md", body: "Hello",
      user: @owner, user_frontmatter: {"tag" => "x"})
  end

  def render_menu(facade: @prompt, kind: :prompt, **options)
    menu = Pages::OptionsMenuComponent.new(
      facade: facade,
      kind: kind,
      update_url: "/acct/prompts/p1",
      download_url: "/acct/prompts/p1/download",
      **options
    )
    yield menu if block_given?
    render_inline menu
  end

  # A note whose folder became a mirror after it was written: the
  # repository's from then on.
  def mirrored_note
    vendor = create_folder!(library: @library, name: "vendor")
    note = create_note!(library: @library, name: "Upstream.md", folder: vendor, user: @owner)
    vendor.create_git_source!(source: "github", source_url: "https://github.com/acme/notes", default_branch: "main")
    Note.facade_from(note.item.reload)
  end

  # --- Menu structure ---

  test "renders one button labeled Options" do
    render_menu

    assert_selector "[data-controller='content-item-options']"
    assert_selector "[data-content-item-options-target='label']", text: "Options"
  end

  test "renders dropdown trigger button with aria attributes" do
    render_menu

    assert_selector "button[aria-haspopup='menu']"
    assert_selector "button[aria-expanded='false']"
    assert_selector "button[aria-label='Options for this prompt']"
  end

  # Nothing is public, so there is no switch to offer and no URL worth
  # handing to somebody who is not already in the library.
  test "offers no visibility options and no copy URL row" do
    render_menu

    refute_selector "[role='option']"
    refute_selector "[data-clipboard-path]"
    refute_text "Public"
    refute_text "Private"
    refute_text "Copy prompt URL"
  end

  test "passes the update URL to the stimulus controller" do
    render_menu

    assert_selector "[data-content-item-options-url-value='/acct/prompts/p1']"
  end

  test "dropdown options panel is hidden by default" do
    render_menu

    assert_selector "[data-content-item-options-target='options'].hidden"
  end

  test "renders copy markdown and download CTAs" do
    render_menu

    assert_selector "[data-controller='clipboard'][data-clipboard-text]", text: "Copy markdown"
    assert_selector "a[href='/acct/prompts/p1/download']", text: "Download .md file"
  end

  test "offers a download with skills only when given its address" do
    render_menu
    assert_no_text "Download with skills"

    render_menu(bundle_download_url: "/acct/prompts/p1?mode=download&bundle=1")
    assert_selector "a[href='/acct/prompts/p1?mode=download&bundle=1']", text: "Download with skills"
  end

  test "renders a kind-specific aria label" do
    render_menu(facade: create_note!(library: @library, name: "Plain.md", user: @owner), kind: :note)

    assert_selector "button[aria-label='Options for this note']"
  end

  test "a skill downloads under its own label and has no markdown to copy" do
    skill = Skill.facade_from(create_skill!(library: @library, name: "ledger", user: @owner))

    render_menu(facade: skill, kind: :skill, download_label: "Download skill")

    assert_text "Download skill"
    assert_no_text "Copy markdown"
  end

  test "markdown source includes frontmatter and body" do
    render_menu

    # The source rides on the copy row's data-clipboard-text, so the shared
    # clipboard controller copies it like any other affordance.
    source = page.find("[data-controller='clipboard'][data-clipboard-text]", text: "Copy markdown")["data-clipboard-text"]
    assert_includes source, "tag: x"
    assert_includes source, "Hello"
  end

  # --- Convert to kind -----------------------------------------------------

  # A note and a prompt are the same row read two ways, so the menu offers
  # the swap, posted to the address the thing already has.
  test "a note offers to become a prompt, addressed by its own path" do
    note = create_note!(library: @library, name: "Thing.md", user: @owner)

    render_menu(facade: note, kind: :note)

    assert_selector "a[data-turbo-method='patch']", text: "Convert to prompt"
    expected = LibraryPathBuilder.page_path(note.path, library: @library, mode: :convert, kind: "prompt")
    assert_selector "a[href='#{expected}']"
  end

  # A prompt offers the reverse, and neither offers itself.
  test "a prompt offers to become a note and nothing else" do
    render_menu

    assert_selector "a[data-turbo-method='patch']", count: 1
    assert_selector "a[data-turbo-method='patch']", text: "Convert to note"
  end

  # --- Delete -----------------------------------------------------------------

  test "Delete archives through the address given, after asking" do
    render_menu(delete_url: "/acct/prompts/p1")

    assert_selector "a[href='/acct/prompts/p1'][data-turbo-method='delete'][data-turbo-confirm='Delete this prompt?']",
      text: "Delete"
  end

  # An Editor edits and does not remove (ContentAccessControl#viewer_archivable).
  test "a role that does not archive is offered no delete" do
    render_menu(delete_url: "/acct/prompts/p1", archivable: false)

    refute_text "Delete"
    assert_text "Copy markdown"
  end

  # --- Read-only (mirrored) content ---

  # A mirrored thing keeps the rows that read it and loses every row that
  # would write: the services would refuse those writes anyway
  # (MirrorReadOnly), and a menu does not offer what is then refused.
  test "a read-only item offers no conversion or delete" do
    render_menu(facade: mirrored_note, kind: :note, delete_url: "/acct/notes/n1")

    assert_selector "[data-content-item-options-target='label']", text: "Read-only"
    refute_text "Convert to"
    refute_text "Delete"
    assert_text "Copy markdown"
  end

  # The bytes are the repository's and the metadata the library's, so a row
  # whose metadata the viewer may change has real options and does not say
  # Read-only.
  test "a read-only item whose metadata is the viewer's still says Options" do
    render_menu(facade: mirrored_note, kind: :note, annotatable: true)

    assert_selector "[data-content-item-options-target='label']", text: "Options"
    refute_text "Convert to"
  end

  test "a viewer who may not write is offered what reads it and nothing that writes" do
    render_menu(editable: false, delete_url: "/acct/prompts/p1")

    assert_selector "[data-content-item-options-target='label']", text: "Read-only"
    refute_text "Convert to"
    refute_text "Delete"
  end

  # --- A host's rows ------------------------------------------------------------

  test "a host's conversions come after the menu's own and before Delete" do
    render_menu(delete_url: "/acct/prompts/p1") { |menu| menu.with_extra_conversion { "A host's conversion" } }

    rows = page.find("[data-content-item-options-target='options']").text
    assert_operator rows.index("Convert to note"), :<, rows.index("A host's conversion")
    assert_operator rows.index("A host's conversion"), :<, rows.index("Delete")
  end

  test "a host's rows come after Delete" do
    render_menu(delete_url: "/acct/prompts/p1") { |menu| menu.with_extra_row { "A host's row" } }

    rows = page.find("[data-content-item-options-target='options']").text
    assert_operator rows.index("Delete"), :<, rows.index("A host's row")
  end
end
