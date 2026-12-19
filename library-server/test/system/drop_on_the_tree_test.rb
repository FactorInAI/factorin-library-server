require "application_system_test_case"

# Files and folders dropped on the sidebar's tree from the desktop, together:
# a folder keeps its shape and a loose file lands beside it. A browser
# cannot be dragged from the desktop by WebDriver, so the drop is dispatched
# with the entries a real one carries: a folder entry to walk and a file
# entry, each backed by a real File.
class DropOnTheTreeTest < ApplicationSystemTestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Field notes", owner: @owner)
  end

  test "folders and loose files dropped on the tree land at the root together" do
    sign_in_through_the_page(@owner)
    visit library_root_path(@library.slug)
    assert_selector "[data-controller~='tree-upload'] [data-droppable-root]", visible: :all, wait: 10

    drop_on("[data-droppable-root]", <<~JS)
      dir("Lumen Brain", [file("Inbox.md", "# Inbox"), dir("Meetings", [file("Kickoff.md", "# Kickoff")])]),
      file("Welcome.md", "# Welcome")
    JS

    assert_selector "#main_content", text: "Welcome", wait: 10
    lumen = Folder.find_by!(library: @library, parent_id: nil, name: "Lumen Brain")
    assert ContentItem.exists?(library: @library, folder: lumen, name: "Inbox.md")
    assert ContentItem.exists?(library: @library, folder: lumen.children.find_by!(name: "Meetings"), name: "Kickoff.md")
    assert ContentItem.exists?(library: @library, folder_id: nil, name: "Welcome.md")
  end

  test "files dropped on a folder land in it" do
    folder = create_folder!(library: @library, name: "Inbox")
    sign_in_through_the_page(@owner)
    visit library_root_path(@library.slug)
    zone = "[data-droppable-payload-value*='#{folder.id}']"
    assert_selector zone, visible: :all, wait: 10

    drop_on(zone, %(file("Note.md", "# Note")))

    assert_selector "#main_content", text: "Inbox", wait: 10
    assert ContentItem.exists?(library: @library, folder: folder, name: "Note.md")
  end

  # A skill takes no row moved in, but takes files, in itself and in its
  # folders alike.
  test "files dropped on a skill's folder land in it" do
    skill = create_skill!(library: @library, name: "triage", user: @owner)
    references = create_folder!(library: @library, name: "references", parent: skill)
    sign_in_through_the_page(@owner)
    visit library_root_path(@library.slug)
    zone = ".file-browser-folder[data-upload-folder-id='#{references.id}']"
    assert_selector zone, visible: :all, wait: 10

    drop_on("#{zone} .file-browser-folder-row", %(file("checklist.md", "# Checklist")))

    # The skill is on the root page already; the new file in the tree is the
    # upload done.
    assert_selector "aside a", text: "checklist", visible: :all, wait: 10
    assert ContentItem.exists?(library: @library, folder: references, name: "checklist.md")
  end

  # A mirror takes no files, so a drop on it is refused rather than landing
  # in the folder around it.
  test "a drop on a mirror is refused, and nothing lands around it" do
    mirror = create_folder!(library: @library, name: "Upstream")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/org/upstream", default_branch: "main")
    sign_in_through_the_page(@owner)
    visit library_root_path(@library.slug)
    row = ".file-browser-folder:has(> div > .file-browser-folder-row a[href$='/Upstream'])"
    assert_selector row, visible: :all, wait: 10

    drop_on("#{row} .file-browser-folder-row", %(file("Note.md", "# Note")))

    assert_selector "[data-tree-upload-target='status']", text: "Files can't be added here.", wait: 5
    assert_not ContentItem.exists?(library: @library, name: "Note.md")
  end

  # What the upload refused stays said under the tree, by its path, whichever
  # batch it was in, while the rest lands.
  test "files the upload refused are named under the tree" do
    before = FactorinLibrary.config.attachment_max_bytes
    FactorinLibrary.config.attachment_max_bytes = 10
    sign_in_through_the_page(@owner)
    visit library_root_path(@library.slug)
    assert_selector "[data-controller~='tree-upload'] [data-droppable-root]", visible: :all, wait: 10

    drop_on("[data-droppable-root]", %(dir("refs", [file("big.png", "x".repeat(20))]), file("Fine.md", "# Fine")))

    assert_selector "[data-tree-upload-target='status']", text: "refs/big.png:", wait: 10
    assert ContentItem.exists?(library: @library, folder_id: nil, name: "Fine.md")
  ensure
    FactorinLibrary.config.attachment_max_bytes = before
  end

  private

  # Dispatch dragover then drop on `selector`, carrying the entries `entries`
  # builds from file(name, text) and dir(name, children).
  def drop_on(selector, entries)
    page.execute_script(<<~JS)
      const file = (name, text) => ({ isFile: true, isDirectory: false, name,
        file: (ok) => ok(new File([text], name, { type: "text/markdown" })) })
      const dir = (name, children) => ({ isFile: false, isDirectory: true, name,
        createReader: () => { let sent = false; return { readEntries: (ok) => { ok(sent ? [] : children); sent = true } } } })
      const entries = [#{entries}]
      const target = document.querySelector(#{selector.to_json})
      const transfer = { types: ["Files"], items: entries.map(e => ({ webkitGetAsEntry: () => e })), dropEffect: "none" }
      for (const type of ["dragover", "drop"]) {
        const event = new Event(type, { bubbles: true, cancelable: true })
        Object.defineProperty(event, "dataTransfer", { value: transfer })
        target.dispatchEvent(event)
      }
    JS
  end
end
