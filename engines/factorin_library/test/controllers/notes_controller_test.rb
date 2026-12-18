# frozen_string_literal: true

require "test_helper"

class NotesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("noter")
    @library = create_library!(name: "Notes", owner: @admin)
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, parent: @tasks, name: "open")
    @note = create_note!(library: @library, name: "Test Note One.md", body: "First body", user: @admin)
    sign_in @admin
  end

  def notes_in_library = ContentItem.where(library: @library, kind: "note")

  # ── Accepting an agent's write ────────────────────────────────────────────
  #
  # One click, on the page showing the thing being kept, not the last row of a
  # dropdown, which is two clicks and a hunt for the single action an agent's
  # write actually asks for.

  def note_written_by_an_agent
    note = create_note!(library: @library, name: "Rewritten.md", user: @admin, body: "one")
    NoteManager.update!(item_id: note.id, user: @admin, body: "two", source: "mcp")
    ContentItem.find(note.id)
  end

  test "a note an agent wrote offers one click to accept it" do
    item = note_written_by_an_agent

    get library_item_url(@library.slug, item.path)

    assert_response :success
    assert_select "a[href*=?]", "mode=accept", text: /Accept AI edits/
  end

  # A note's page subscribes to live updates, so a cached copy would show a
  # stale page with no live stream behind it. Turbo reads the first
  # turbo-cache-control in <head> and nothing in <body>, so there is one tag,
  # in <head>, and it says no-cache.
  test "a note's page is never restored from Turbo's cache" do
    get library_item_url(@library.slug, @note.path)

    assert_response :success
    assert_select "head meta[name='turbo-cache-control']", count: 1 do |tags|
      assert_equal "no-cache", tags.first["content"]
    end
    assert_select "body meta[name='turbo-cache-control']", count: 0
  end

  test "a note nobody's agent touched is not asked about" do
    get library_item_url(@library.slug, @note.path)

    assert_response :success
    assert_select "a", {text: /Accept AI edits/, count: 0}
  end

  test "accepting clears the mark and the CTA with it" do
    item = note_written_by_an_agent

    patch library_item_url(@library.slug, item.path, mode: "accept")

    assert item.reload.current_version.accepted?
    assert_nil item.ai_status

    get library_item_url(@library.slug, item.path)
    assert_select "a", {text: /Accept AI edits/, count: 0}
  end

  # The listing draws the row the dashboard draws, the kind's page icon first.
  test "index rows lead with the note's icon" do
    get notes_url
    assert_response :success
    assert_select "svg[data-icon='file']", minimum: 1
  end

  # The same rows the library page recaps: live, and the library's own rather
  # than a mirror's (IndexRow.outside_mirrors).
  test "index leaves out a mirror's notes and archived ones" do
    mirror = create_folder!(library: @library, name: "vendor-docs")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "main")
    NoteManager.create!(library: @library, user: @admin, folder: mirror, name: "Mirrored Guide.md",
      body: "x", from_git_sync: true)
    archived = NoteManager.create!(library: @library, user: @admin, name: "Gone.md", body: "x")
    NoteManager.archive!(item_id: archived.id)

    get notes_url
    assert_response :success
    assert_includes response.body, @note.name
    assert_not_includes response.body, "Mirrored Guide.md"
    assert_not_includes response.body, "Gone.md"
  end

  # A kind's listing is a view over the library, and the heading says so with
  # the way back linked.
  test "index heading is a breadcrumb back to the library" do
    get notes_url
    assert_response :success
    assert_select "h1", text: %r{\ALibrary\s*/\s*Notes\z}
    assert_select "h1 a[href='#{library_root_path(@library.slug)}']", text: "Library"
  end

  # "View in browser" and "Print" are one page: the note in prose, with no app
  # chrome, and the print flag is what asks the browser to print it.
  test "a note reads on a page of its own, and prints from the same page" do
    get library_item_url(@library.slug, @note.to_param, mode: :read)
    assert_response :success
    assert_select "article.prose h1", text: @note.name
    assert_select "body[data-controller=print]", count: 0

    get library_item_url(@library.slug, @note.to_param, mode: :read, print: 1)
    assert_select "body[data-controller=print]"
  end

  # A note's path ends in .md, which Rails reads as a format, so the format is
  # forced. Read that way, a signed-out browser would be answered with an
  # empty markdown 401: a blank page instead of the sign-in form.
  test "a signed-out browser visiting a note is sent to sign in" do
    reset!
    get library_item_url(@library.slug, @note.to_param), headers: {"Accept" => "text/html,application/xhtml+xml,*/*;q=0.8"}
    assert_response :redirect
    assert_equal sign_in_page_path, URI(response.location).path
  end

  def notes_url
    library_root_url(@library.slug, kind: "note")
  end

  def note_url(note)
    library_item_url(@library.slug, note.to_param)
  end

  def new_note_url
    library_root_url(@library.slug, mode: "new", kind: "note")
  end

  def upload_notes_url
    library_root_url(@library.slug, mode: "upload", kind: "note")
  end

  def md_upload(filename, content, content_type: "text/markdown")
    Rack::Test::UploadedFile.new(StringIO.new(content), content_type, original_filename: filename)
  end

  def edit_note_url(note)
    library_item_url(@library.slug, note.to_param, mode: "edit")
  end

  test "the drop zone names the folder the menu was opened on" do
    folder = @tasks
    get new_note_url, params: {folder_id: folder.id}

    assert_response :success
    assert_select "li[role=option][data-id=?][aria-selected=true]", folder.id.to_s
    assert_match "#{folder.path}/#{ContentItem.untitled_name("note")}", response.body
  end

  test "should upload multiple markdown notes" do
    assert_difference(-> { notes_in_library.count }, 2) do
      post upload_notes_url, params: {
        files: [
          md_upload("Meeting Notes.md", "# Notes\n\nHello"),
          md_upload("roadmap.md", "---\nstatus: draft\n---\n# Roadmap")
        ]
      }
    end

    names = notes_in_library.order(created_at: :desc).limit(2).pluck(:name)
    assert_includes names, "Meeting Notes.md"
    assert_includes names, "roadmap.md"
  end

  # The drive's rule, applied by the upload form too: markdown becomes a note,
  # everything else becomes an attachment. Nothing is dropped.
  test "a mixed upload becomes notes and attachments, and drops nothing" do
    assert_difference -> { @library.content_items.where(kind: "note").count }, 1 do
      assert_difference -> { @library.content_items.where(kind: "attachment").count }, 2 do
        post upload_notes_url, params: {
          files: [
            md_upload("Plan.md", "# Plan"),
            Rack::Test::UploadedFile.new(StringIO.new("print('hi')\n"), "text/x-python",
              original_filename: "analyze.py"),
            Rack::Test::UploadedFile.new(StringIO.new("\x89PNG\r\n\x1a\n".b), "image/png",
              original_filename: "diagram.png")
          ]
        }
      end
    end

    names = @library.content_items.where(kind: "attachment").pluck(:name)
    assert_includes names, "analyze.py", "the extension is what the bytes are"
    assert_includes names, "diagram.png"
  end

  # A .py in the library is a text attachment, so it stays editable — the reason
  # a source file can stop being a note without losing anything.
  test "an uploaded source file is text in the payload, not an opaque blob" do
    post upload_notes_url, params: {
      files: [Rack::Test::UploadedFile.new(StringIO.new("print('hi')\n"), "text/x-python",
        original_filename: "analyze.py")]
    }

    item = @library.content_items.where(kind: "attachment", name: "analyze.py").last
    assert Attachment.load(item.id).inline?
    assert_equal "print('hi')\n", Attachment.load(item.id).text
  end

  # The form posts the name without its .md, so the round trip has to put back
  # exactly one — and a save that changed nothing must not read as a rename,
  # which would rewrite paths and refresh the whole tree on every edit.
  test "saving a note without the extension keeps the same file" do
    note = @note
    original = note.name
    assert original.end_with?(".md")

    refresh_calls = []
    LibraryTreeBroadcaster.stub(:broadcast_tree_refresh, ->(**kw) { refresh_calls << kw }) do
      patch library_item_path(@library.slug, note.path),
        params: {note: {name: original.delete_suffix(".md"), body: "changed"}}
    end

    assert_equal original, note.item.reload.name
    assert_empty refresh_calls, "an unchanged name is not a rename"
  end

  test "renaming from the form still renames, and still lands on one .md" do
    note = @note

    patch library_item_path(@library.slug, note.path),
      params: {note: {name: "A New Name", body: "changed"}}

    assert_equal "A New Name.md", note.item.reload.name
  end

  # Saved from inside the form's Turbo frame, a plain redirect would leave the
  # address bar on the old name and every relative link around the note a 404.
  test "renaming from the form over Turbo lands on the renamed note's own path" do
    note = @note

    patch library_item_path(@library.slug, note.path),
      params: {note: {name: "A New Name", body: "changed"}}, headers: turbo_headers

    assert_navigates_to library_item_path(@library.slug, note.item.reload.path)
    assert_includes response.body, "navigate_frame"
  end

  test "upload preserves frontmatter and strips it from body" do
    post upload_notes_url, params: {
      files: [md_upload("spec.md", "---\nstatus: draft\n---\n# Spec body")]
    }

    doc = Note.load(notes_in_library.find_by!(name: "spec.md").id)
    assert_equal "# Spec body", doc.body.strip
    assert_equal "draft", doc.payload["user_frontmatter"]["status"]
  end

  test "single upload redirects to the new note" do
    post upload_notes_url, params: {files: [md_upload("solo.md", "body")]},
      headers: turbo_headers
    assert_navigates_to library_item_path(@library.slug, notes_in_library.find_by!(name: "solo.md").path)
  end

  test "upload with no files reports an error" do
    assert_no_difference(-> { notes_in_library.count }) do
      post upload_notes_url, params: {files: []}, headers: turbo_headers
    end
    assert_response :success
  end

  test "should create note" do
    assert_difference(-> { notes_in_library.count }) do
      post notes_url, params: {note: {name: "New Unique Note Title", body: "Created body"}}
    end

    assert_response :redirect
    assert_match(%r{/#{@library.slug}/New%20Unique%20Note%20Title\.md\z}, @response.redirect_url)
  end

  # The path bar states where the file is in the library: the enclosing folder's
  # cached path plus the note's name.
  test "show states the note's library path" do
    note = create_note!(library: @library, folder: @open, name: "Filed Away.md")

    get note_url(note)

    assert_response :success
    assert_select ".font-mono", text: /tasks\/open\/Filed Away\.md/
  end

  test "should update note" do
    patch note_url(@note), params: {note: {name: @note.name, body: "Updated body"}}

    assert_response :redirect
    assert_equal "Updated body\n", Note.load(@note.id).body
  end

  test "a license param is ignored: a note inherits its folder's license" do
    patch note_url(@note), params: {note: {name: @note.name, license: "CC-BY-4.0"}}

    assert_response :redirect
    item = ContentItem.find(@note.id)
    refute item.current_payload.key?("license")
    assert_equal item.effective_license || "None", Note.load(@note.id).license
  end

  # The page you delete from IS the item's own page, so redirect_back_or_to
  # would land every delete on a 404 and Turbo would report "Content missing".
  # Its fallback never fires, because a Referer is always there.
  test "deleting a note lands on the folder that held it, not on the page just deleted" do
    folder = create_folder!(library: @library, name: "holder")
    note = NoteManager.create!(library: @library, folder: folder, name: "Doomed.md",
      body: "x", user: @admin)
    page = library_item_url(@library.slug, note.path)

    delete page, headers: {"Referer" => page}

    assert_redirected_to library_item_path(@library.slug, folder.path)
    follow_redirect!
    assert_response :success
  end

  test "deleting a note at the library root lands on the root" do
    note = NoteManager.create!(library: @library, name: "Loose.md", body: "x", user: @admin)
    page = library_item_url(@library.slug, note.path)

    delete page, headers: {"Referer" => page}

    assert_redirected_to library_root_path(@library.slug)
    follow_redirect!
    assert_response :success
  end

  # The kind is not part of the address, so conversion cannot move the page:
  # it lands back on the URL the note already had.
  test "convert turns a note into a prompt and keeps its address" do
    address = library_item_path(@library.slug, @note.item.path)

    patch library_item_url(@library.slug, @note.to_param, mode: "convert"), params: {kind: "prompt"}

    item = @note.item.reload
    assert_equal "prompt", item.kind
    assert_redirected_to address
    assert_equal address, library_item_path(@library.slug, item.path)
  end

  # ── Moving (ContentMoving) ────────────────────────────────────────────────

  test "move relocates the note into the chosen folder" do
    folder = @tasks

    patch library_item_url(@library.slug, @note.path, mode: "move"),
      params: {folder_id: folder.id}, as: :turbo_stream

    assert_response :success
    assert_includes response.body, "Note moved"
    assert_equal folder.id, @note.item.reload.folder_id
  end

  test "update with a folder selection moves the note" do
    folder = @open

    patch library_item_url(@library.slug, @note.path),
      params: {note: {name: @note.name, body: @note.body, folder_id: folder.id}}

    assert_response :redirect
    assert_equal folder.id, @note.item.reload.folder_id
  end
end
