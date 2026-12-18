# frozen_string_literal: true

require "test_helper"

module ContentItems
  # The page of a note, a prompt or an attachment: the bar above it that says
  # where the file is, the actions it offers whoever is looking, and the tabs
  # over it. What a host adds to the page is the host's to test.
  class PageComponentTest < ViewComponent::TestCase
    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Pages", owner: @owner)
    end

    # The page's links are the library's paths (LibraryPaths), which a page's
    # controller gives its views.
    def render_page(facade, kind: :note, form_object: nil, **options)
      form_object ||= NoteForm.new({}, note: facade)
      options = {readonly: true, member: true}.merge(options)
      component = ContentItems::PageComponent.new(facade: facade, form_object: form_object, kind: kind,
        library: @library, user: @owner, **options)
      yield component if block_given?
      with_controller_class(NotesController) do
        vc_test_controller.send(:current_library=, @library)
        render_inline(component)
      end
    end

    def tab_labels = page.all("a[data-content-tabs-target='tab']").map { |tab| tab.text.strip }

    def page_path(record, **) = LibraryPathBuilder.page_path(record, library: @library, **)

    # -- The path bar ---------------------------------------------------------
    #
    # There is one namespace — a folder chain and a filename — so the path the
    # bar shows is exactly the path the library, a link and every other
    # surface use. No owner to name.

    def bar_text(facade:, kind:)
      ContentItems::PageComponent.new(facade: facade, form_object: facade.item, kind: kind, readonly: true).file_path
    end

    test "a note in a folder shows its folder chain" do
      tasks = create_folder!(library: @library, name: "tasks")
      open = create_folder!(library: @library, name: "open", parent: tasks)
      note = create_note!(library: @library, name: "Filed Away.md", folder: open)

      assert_equal "tasks/open/Filed Away.md", bar_text(facade: note, kind: :note)
    end

    test "a note at the library root is just its name" do
      note = create_note!(library: @library, name: "Loose Note.md")

      assert_equal "Loose Note.md", bar_text(facade: note, kind: :note)
    end

    test "a prompt reads the same way — the kind is not in the path" do
      tasks = create_folder!(library: @library, name: "tasks")
      prompt = create_prompt!(library: @library, name: "Summarize.md", folder: tasks)

      assert_equal "tasks/Summarize.md", bar_text(facade: prompt, kind: :prompt)
    end

    # -- Before it exists -----------------------------------------------------

    # The bar on an unsaved note names the file that is about to exist, so the
    # extension is on it from the first render. Capitalized, because it stands
    # in for a name a person would write.
    def new_bar_text(kind:, name: nil)
      ContentItems::PageComponent.new(
        facade: nil, form_object: ContentItem.new(kind: kind.to_s, name: name), kind: kind, readonly: false
      ).file_path
    end

    test "a new note is Untitled.md before anything is typed" do
      assert_equal "Untitled.md", new_bar_text(kind: :note)
    end

    test "the bar shows the extension the note will get, not what was typed" do
      assert_equal "Meeting notes.md", new_bar_text(kind: :note, name: "Meeting notes")
    end

    test "a typed extension is not doubled" do
      assert_equal "Meeting notes.md", new_bar_text(kind: :note, name: "Meeting notes.md")
    end

    # -- The Name field ------------------------------------------------------
    #
    # A note is markdown by definition, so nobody types or reads the .md. The
    # path bar above the field still shows it, because that is the file's
    # address rather than its name.

    def name_field(facade:, kind:)
      ContentItems::PageComponent.new(facade: facade, form_object: facade.item, kind: kind, readonly: true).name_field_value
    end

    test "the Name field shows a note without its extension" do
      note = create_note!(library: @library, name: "Meeting notes.md")

      assert_equal "Meeting notes", name_field(facade: note, kind: :note)
      assert_equal "Meeting notes.md", bar_text(facade: note, kind: :note),
        "the path bar still names the file"
    end

    test "a prompt's Name field reads the same way" do
      prompt = create_prompt!(library: @library, name: "Summarize.md")

      assert_equal "Summarize", name_field(facade: prompt, kind: :prompt)
    end

    # Only an exact lowercase .md comes off. Taking .MD as well would mean
    # writing it back lowercase, renaming a file nobody asked to rename.
    test "an uppercase extension is left visible rather than silently rewritten" do
      note = create_note!(library: @library, name: "README.MD")

      assert_equal "README.MD", name_field(facade: note, kind: :note)
    end

    # -- What the page offers --------------------------------------------------

    test "a reader who may write the note is offered Edit, on the same page" do
      note = create_note!(library: @library, name: "Plan.md")

      render_page(note, viewer_editable: true)

      assert_selector "[data-path-bar]", text: "Plan.md"
      assert_selector "a.btn[href='#{page_path(note, mode: :edit)}']", text: "Edit"
    end

    test "a reader who may not write it is offered no Edit" do
      note = create_note!(library: @library, name: "Plan.md")

      render_page(note, viewer_editable: false)

      assert_no_selector "a.btn", text: /\AEdit\z/
    end

    # Nothing under a mirror is edited here, so nothing offers to, whatever the
    # viewer's role.
    test "a note under a mirror offers no Edit" do
      vendor = create_folder!(library: @library, name: "vendor")
      note = create_note!(library: @library, name: "Upstream.md", folder: vendor)
      vendor.create_git_source!(source: "github", source_url: "https://github.com/acme/notes", default_branch: "main")

      render_page(Note.facade_from(note.item.reload), viewer_editable: true)

      assert_no_selector "a.btn", text: /\AEdit\z/
    end

    test "a member reads through the options menu" do
      note = create_note!(library: @library, name: "Plan.md")

      render_page(note, member: true)

      assert_selector "[data-controller='content-item-options'] button[aria-label='Options for this note']"
      assert_no_selector "a.btn", text: "Download .md"
    end

    # The menu is the whole library's; what a custom member keeps is the bytes
    # a grant shows them.
    test "a custom member is offered the download and no options menu" do
      note = create_note!(library: @library, name: "Plan.md")

      render_page(note, member: false)

      assert_no_selector "[data-controller='content-item-options']"
      assert_selector "a.btn[href='#{page_path(note, mode: :download)}']", text: "Download .md"
    end

    test "a custom member's attachment downloads as a file" do
      attachment = create_attachment!(library: @library, name: "diagram.png")

      render_page(attachment, kind: :attachment, form_object: AttachmentForm.new({}, attachment: attachment),
        member: false, main_tab_label: "File")

      assert_selector "a.btn[href='#{page_path(attachment, mode: :download, download: true)}']", text: "Download file"
      assert_equal ["File", "Version history"], tab_labels
    end

    # A model's write waits on a person, and the page asks for the one answer.
    test "a write an agent made is offered for acceptance" do
      note = create_note!(library: @library, name: "Plan.md", body: "mine")
      ContentVersionImporter.call(content_item: note.item, payload: {"body" => "an agent's"}, user: @owner, source: "mcp")

      render_page(Note.facade_from(note.item.reload), viewer_editable: true)

      assert_selector "a[href='#{page_path(note, mode: :accept)}'][data-turbo-method='patch']", text: "Accept AI edits"
    end

    # -- The tabs -------------------------------------------------------------

    test "the page and its version history are the tabs, the history tab only where it is read" do
      note = create_note!(library: @library, name: "Plan.md")

      render_page(note)
      assert_equal ["Note", "Version history"], tab_labels

      render_page(note, histories: false)
      assert_no_selector "[data-controller='content-tabs']"
      assert_selector "[data-path-bar]", text: "Plan.md"
    end

    # A thing that does not exist yet has nothing to keep.
    test "a new note is the page alone, with no tabs over it" do
      render_page(nil, form_object: NoteForm.new({}), readonly: false, member: nil)

      assert_no_selector "[data-controller='content-tabs']"
      assert_selector "[data-path-bar]", text: "Untitled.md"
      assert_selector "button[type=submit][form='content_item_form']", text: "Create"
      assert_selector "[data-controller='unsaved-text']"
    end

    # -- What a host adds ------------------------------------------------------

    test "a host's property section is drawn among the properties, told whether the page reads" do
      note = create_note!(library: @library, name: "Plan.md")
      section = ->(_form, readonly) { Ui::EmptyStateComponent.new(message: "A host's section, #{readonly ? "read" : "edited"}") }

      render_page(note) { |page| page.with_property_section(builder: section) }
      assert_text "A host's section, read"

      render_page(note, readonly: false) { |page| page.with_property_section(builder: section) }
      assert_text "A host's section, edited"
    end

    test "a host's live updates go ahead of the page, their data on its wrapper beside the page's own" do
      note = create_note!(library: @library, name: "Plan.md")
      live = ->(page) { page.with_live_updates(data: {controller: "ticker", ticker_id_value: 7}) { "Kept live" } }

      render_page(note) { |page| live.call(page) }
      assert_text "Kept live"
      assert_selector "div[data-controller='ticker'][data-ticker-id-value='7'] [data-path-bar]"

      render_page(note, readonly: false) { |page| live.call(page) }
      assert_selector "div[data-controller='ticker unsaved-text'] [data-path-bar]"
    end
  end
end
