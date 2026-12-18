# frozen_string_literal: true

require "test_helper"

# An attachment is a first-class kind: created from the web and looked at
# without downloading, like any other.
class AttachmentsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @admin = create_user!("attacher")
    @library = create_library!(name: "Attachments", owner: @admin)
    @tasks = create_folder!(library: @library, name: "tasks")
    sign_in @admin
  end

  def upload(name, bytes, type)
    Rack::Test::UploadedFile.new(StringIO.new(bytes), type, original_filename: name)
  end

  def create_attachment(name: "diagram.png")
    create_attachment!(library: @library, name: name)
  end

  # ── The index ─────────────────────────────────────────────────────────────

  # The library page's "View all" for attachments: ?kind=attachment dispatches
  # to an index action.
  test "the attachments index lists the library's attachments, with the way back" do
    attachment = create_attachment

    get library_root_url(@library.slug, kind: "attachment")

    assert_response :success
    assert_includes response.body, attachment.name
    assert_select "h1", text: %r{\ALibrary\s*/\s*Attachments\z}
    assert_select "input[placeholder='Find an attachment…']"
  end

  # An attachment an agent placed is not awaiting acceptance, so its row draws
  # the plain attachment icon, never the green check of an unaccepted edit.
  test "an attachment an agent wrote is listed without the unaccepted mark" do
    attachment = create_attachment(name: "notes.txt")
    AttachmentManager.update!(item_id: attachment.id, user: @admin, source: "mcp",
      io: StringIO.new("written by an agent"), byte_size: 19, content_type: "text/plain")

    get library_root_url(@library.slug, kind: "attachment")

    assert_response :success
    assert_select "svg[data-icon='file-check']", count: 0
  end

  # ── Adding ────────────────────────────────────────────────────────────────

  test "create stores one attachment per file, keeping the whole filename" do
    assert_difference -> { @library.content_items.where(kind: "attachment").count }, 2 do
      post library_root_path(@library.slug, kind: "attachment"), params: {
        files: [upload("diagram.png", sample_png, "image/png"),
          upload("notes.pdf", "%PDF-1.4 fake", "application/pdf")]
      }
    end

    names = @library.content_items.where(kind: "attachment").order(created_at: :desc).limit(2).pluck(:name)
    assert_includes names, "diagram.png"
    assert_includes names, "notes.pdf"
  end

  # The note uploader skips binary files — payloads are JSON text, so a binary
  # one would corrupt them. Binary is the whole point here.
  test "create accepts the binary files the note uploader refuses" do
    assert_difference -> { @library.content_items.where(kind: "attachment").count }, 1 do
      post library_root_path(@library.slug, kind: "attachment"),
        params: {files: [upload("archive.zip", "PK\x03\x04\xFF\xFE".b, "application/zip")]}
    end
  end

  test "create lands on the attachment it stored" do
    post library_root_path(@library.slug, kind: "attachment"),
      params: {files: [upload("diagram.png", sample_png, "image/png")]}

    attachment = @library.content_items.find_by!(kind: "attachment", name: "diagram.png")
    assert_redirected_to LibraryPathBuilder.page_path(attachment, library: @library.slug)
  end

  test "create files them in the chosen folder" do
    folder = @tasks

    post library_root_path(@library.slug, kind: "attachment"),
      params: {files: [upload("diagram.png", sample_png, "image/png")], folder_id: folder.id}

    assert_equal folder.id, @library.content_items.where(kind: "attachment").order(:created_at).last.folder_id
  end

  test "create with no files says so instead of succeeding quietly" do
    assert_no_difference -> { @library.content_items.count } do
      post library_root_path(@library.slug, kind: "attachment"),
        params: {files: []}, headers: turbo_headers
    end
    # The uploader drives this form itself and asks for a stream, so that is the
    # branch under test here. assert_navigates_to asserts where it sent us
    # without pinning which of the two ways it said so.
    assert_navigates_to library_root_path(@library.slug, mode: "new", kind: "attachment")
  end

  # Which form you happened to open does not decide what a file is. The note
  # form routes a .py to an attachment; this is the same rule from the other
  # side.
  test "a markdown file uploaded here becomes a note, not an attachment" do
    assert_difference -> { @library.content_items.where(kind: "note").count }, 1 do
      assert_no_difference -> { @library.content_items.where(kind: "attachment").count } do
        post library_root_path(@library.slug, kind: "attachment"), params: {
          files: [upload("Plan.md", "# Plan\n\nbody", "text/markdown")]
        }
      end
    end

    assert @library.content_items.exists?(kind: "note", name: "Plan.md")
  end

  test "a mixed upload here splits the same way it does on the note form" do
    assert_difference -> { @library.content_items.where(kind: "note").count }, 1 do
      assert_difference -> { @library.content_items.where(kind: "attachment").count }, 1 do
        post library_root_path(@library.slug, kind: "attachment"), params: {
          files: [upload("Plan.md", "# Plan", "text/markdown"),
            upload("diagram.png", sample_png, "image/png")]
        }
      end
    end
  end

  # ── Reading ───────────────────────────────────────────────────────────────

  # An image is previewed on its page, not handed over as a download.
  test "show previews the file rather than downloading it" do
    attachment = create_attachment

    get library_item_path(@library.slug, attachment.path)

    assert_response :success
    assert_nil response.headers["Content-Disposition"]
  end

  # On a disk the bytes come from this host; a bucket redirects to its own URL.
  test "download hands over the bytes as a save" do
    with_disk_storage do
      attachment = create_attachment

      get library_item_path(@library.slug, attachment.path, mode: "download", download: true)

      assert_response :success
      assert_match(/attachment/, response.headers["Content-Disposition"])
      assert_equal sample_png, response.body
    end
  end

  # The preview's <img> and <iframe> need the bytes inline, not as a download.
  test "download without the flag serves inline, which is what the preview needs" do
    with_disk_storage do
      attachment = create_attachment

      get library_item_path(@library.slug, attachment.path, mode: "download")

      assert_response :success
      assert_match(/inline/, response.headers["Content-Disposition"])
    end
  end

  # Bytes served inline from this origin run in an opaque one, as the preview's
  # iframe runs them: an HTML file opened in a tab of its own must not get the
  # app's cookies.
  test "inline bytes are sandboxed, and a save is not" do
    attachment = create_attachment!(library: @library, name: "page.html",
      bytes: "<script>alert(1)</script>", content_type: "text/html")

    get library_item_path(@library.slug, attachment.path, mode: "download")
    policy = response.headers["Content-Security-Policy"].to_s
    assert_includes policy, "sandbox allow-scripts"
    refute_includes policy, "allow-same-origin"

    get library_item_path(@library.slug, attachment.path, mode: "download", download: true)
    assert_nil response.headers["Content-Security-Policy"]
  end

  # The options menu offers both: the bytes saved, and the bytes opened in a
  # tab. "Download file" asks for a save, so it does not open them.
  test "the options menu offers a download and a view in the browser" do
    attachment = create_attachment

    get library_item_path(@library.slug, attachment.path)

    assert_response :success
    assert_select "a[href*='download=true']", text: /Download file/
    assert_select "a[target=_blank][rel=noopener]", text: /View in browser/ do |links|
      refute_includes links.first["href"], "download=true"
    end
  end

  # The viewer's text branch is gated on file_content, so #show passes it: a
  # .py in the library is shown, not "This file type cannot be previewed in
  # the browser".
  test "a text attachment renders as code, not as unpreviewable" do
    attachment = create_text(name: "analyze.py", body: "print('hi')\n")

    get library_item_path(@library.slug, attachment.path)

    assert_response :success
    assert_select "textarea", text: /print\('hi'\)/
    assert_select "p", text: /cannot be previewed/, count: 0
  end

  test "a text attachment past the inline threshold still renders" do
    body = "x = 1\n" * 4000  # over 8 KB, so its bytes live in storage
    attachment = create_text(name: "big.py", body: body)
    refute attachment.inline?

    get library_item_path(@library.slug, attachment.path)

    assert_response :success
    assert_select "p", text: /cannot be previewed/, count: 0
  end

  # Binary has no text to show and must not be read as if it did — it takes the
  # image branch off its download URL.
  test "a binary attachment is previewed as an image, not as text" do
    attachment = create_attachment

    get library_item_path(@library.slug, attachment.path)

    assert_response :success
    assert_select "img"
  end

  test "preview_text declines binary and oversized files" do
    assert_nil create_attachment.preview_text(max_bytes: 10.megabytes),
      "a PNG has no text to show"
    assert_equal "print('hi')\n",
      create_text(name: "a.py", body: "print('hi')\n").preview_text(max_bytes: 10.megabytes)
    assert_nil create_text(name: "b.py", body: "x" * 100).preview_text(max_bytes: 10),
      "past the ceiling the viewer offers a download instead"
  end

  # ── Editing ───────────────────────────────────────────────────────────────
  #
  # Every non-markdown file in the library is an attachment, so most attachments
  # are source files. A .py you cannot open is not a file.

  def create_text(name: "analyze.py", body: "print('hi')\n")
    create_attachment!(library: @library, name: name, bytes: body,
      content_type: "text/x-python")
  end

  test "a text attachment opens in the editor, with its language" do
    attachment = create_text

    get library_item_path(@library.slug, attachment.path, mode: "edit")

    assert_response :success
    assert_select "textarea#attachment_body"
  end

  # Text opens in the editor by what its bytes are, not by whether they were
  # small enough to be held inline. An HTML page over the threshold lives in
  # storage, and still gets the editor rather than the drop zone.
  test "an HTML attachment past the inline threshold opens in the editor" do
    body = "<html><body>\n" + ("<p>A line of the page.</p>\n" * 400) + "</body></html>\n"
    attachment = create_attachment!(library: @library, name: "page.html", bytes: body,
      content_type: "text/html")
    refute attachment.inline?, "over 8 KB, so its bytes live in storage"

    get library_item_path(@library.slug, attachment.path, mode: "edit")

    assert_response :success
    assert_select "textarea#attachment_body", text: /A line of the page/
    assert_select "[data-controller=?]", "file-drop", count: 0

    patch library_item_path(@library.slug, attachment.path),
      params: {attachment: {body: "<html>edited</html>\n"}}

    assert_equal "<html>edited</html>\n", Attachment.load(attachment.item.id).body.to_s
  end

  # The save answers in the shape the request asked for: a turbo stream to a
  # form that submits natively would paint `<turbo-stream>` into the page as
  # text and lose its flash. Both shapes are asserted because both happen:
  # Turbo forms ask for the stream, everything else gets a redirect it can
  # follow.
  test "a plain save redirects, rather than painting a stream into the page" do
    attachment = create_text

    patch library_item_path(@library.slug, attachment.path),
      params: {attachment: {body: "print('bye')\n"}}

    assert_redirected_to library_item_path(@library.slug, attachment.path)
    assert_equal "analyze.py saved.", flash[:notice]
  end

  test "a Turbo save still answers with the stream that navigates the frame" do
    attachment = create_text

    patch library_item_path(@library.slug, attachment.path),
      params: {attachment: {body: "print('bye')\n"}}, headers: turbo_headers

    assert_equal "text/vnd.turbo-stream.html", response.media_type
    assert_navigates_to library_item_path(@library.slug, attachment.path)
  end

  # The options menu reads {url} off the response. Answering it with a stream
  # would make response.json() throw, and the failure would go to
  # console.error where nobody sees it.
  test "the options menu gets JSON back when it saves a change" do
    attachment = create_attachment

    patch library_item_path(@library.slug, attachment.path),
      params: {attachment: {name: attachment.name}}.to_json,
      headers: {"Content-Type" => "application/json",
                "Accept" => "application/json, text/vnd.turbo-stream.html"}

    assert_equal "application/json", response.media_type
    assert_equal library_item_path(@library.slug, attachment.path),
      response.parsed_body["url"]
  end

  # The form draws a path bar and the viewer inside it draws none, so the page
  # carries one strip, and it shows the size.
  test "the form draws one path bar, and it carries the size" do
    attachment = create_attachment

    get library_item_path(@library.slug, attachment.path)

    assert_response :success
    assert_select "[data-path-bar]", count: 1
    assert_select "[data-path-bar]",
      text: /#{Regexp.escape(ActiveSupport::NumberHelper.number_to_human_size(attachment.byte_size))}/
  end

  test "saving writes a new version rather than replacing the file" do
    attachment = create_text

    assert_difference -> { attachment.item.content_versions.count }, 1 do
      patch library_item_path(@library.slug, attachment.path),
        params: {attachment: {body: "print('bye')\n"}}
    end

    assert_equal "print('bye')\n", Attachment.load(attachment.item.id).body
  end

  # A PNG has no body to edit, but it has a name and a license like everything
  # else in the library, so it has an edit page too.
  test "a binary attachment opens the form, carrying no body field" do
    attachment = create_attachment

    get library_item_path(@library.slug, attachment.path, mode: "edit")

    assert_response :success
    assert_select "textarea#attachment_body", {count: 0},
      "a body field over binary would post an empty string and save the file away to nothing"
    assert_select "input[name=?]", "attachment[name]"
  end

  # The reason the body field above must not be there: an empty textarea posts
  # "", and #update reads any non-nil body as new bytes.
  test "editing a binary attachment's name leaves its bytes alone" do
    attachment = create_attachment

    assert_no_difference -> { attachment.item.content_versions.count } do
      patch library_item_path(@library.slug, attachment.path),
        params: {attachment: {name: "renamed.png"}}
    end

    reloaded = Attachment.load(attachment.item.id)
    assert_equal "renamed.png", reloaded.name
    assert_equal sample_png, reloaded.body
  end

  # ── Replacing a file ──────────────────────────────────────────────────────
  #
  # A file that is not text is edited by replacing it whole. The panel that
  # would hold an editor holds a drop zone instead, and it posts through the
  # same #update everything else does.

  test "the edit page for a binary attachment offers a drop zone, not an editor" do
    attachment = create_attachment

    get library_item_path(@library.slug, attachment.path, mode: "edit")

    assert_response :success
    # Without the enctype the file field posts nothing at all.
    assert_select "form#content_item_form[enctype=?]", "multipart/form-data"
    assert_select "input[type=file][name=?]", "attachment[file]"
    assert_select "[data-controller=?]", "file-drop"
  end

  test "dropping a file replaces the bytes and keeps the name" do
    attachment = create_attachment

    assert_difference -> { attachment.item.content_versions.count }, 1 do
      patch library_item_path(@library.slug, attachment.path), params: {
        attachment: {name: "diagram.png",
                     file: upload("something-else.png", "replacement bytes", "image/png")}
      }
    end

    reloaded = Attachment.load(attachment.item.id)
    assert_equal "diagram.png", reloaded.name, "the file's own name is not the item's name"
    assert_equal "replacement bytes", reloaded.body
  end

  test "a replacement and a rename in one save are one version" do
    attachment = create_attachment

    assert_difference -> { attachment.item.content_versions.count }, 1 do
      patch library_item_path(@library.slug, attachment.path), params: {
        attachment: {name: "chart.png", file: upload("x.png", "replacement bytes", "image/png")}
      }
    end

    reloaded = Attachment.load(attachment.item.id)
    assert_equal "chart.png", reloaded.name
    assert_equal "replacement bytes", reloaded.body
  end

  # The whole reason a save is source "editor": it never coalesces, so the
  # replaced version keeps its own storage key and the bytes are still there to
  # come back to.
  test "rolling back after a replacement brings the original bytes back" do
    attachment = create_attachment

    patch library_item_path(@library.slug, attachment.path), params: {
      attachment: {name: "diagram.png", file: upload("x.png", "replacement bytes", "image/png")}
    }
    item = ContentItem.find(attachment.item.id)
    assert_equal 2, item.current_version.version_number

    ContentItemRestorer.call(content_item: item, target_version_number: 1, user: @admin)

    assert_equal sample_png, Attachment.load(item.id).body
  end

  test "an empty file field is not a replacement" do
    attachment = create_attachment

    assert_no_difference -> { attachment.item.content_versions.count } do
      patch library_item_path(@library.slug, attachment.path),
        params: {attachment: {name: "diagram.png", file: ""}}
    end

    assert_equal sample_png, Attachment.load(attachment.item.id).body
  end

  # The update glob has to sit after the member routes or it swallows them —
  # PATCH /attachments/foo.py/move would reach #update with a slug of
  # "foo.py/move".
  test "move still routes past the update glob" do
    attachment = create_text
    folder = @tasks

    patch library_item_path(@library.slug, attachment.path, mode: "move"),
      params: {folder_id: folder.id}

    assert_equal folder.id, attachment.item.reload.folder_id
  end

  # Dragging a file onto a folder is one of the two ways to move an attachment,
  # and the drop posts a flat JSON body — the shape
  # FileBrowser::LibraryTreeComponent builds into its droppable payload. Posting
  # the shape the UI actually sends is the whole point of this test: a nested
  # one passes while the feature is broken.
  test "a drag-and-drop payload moves the attachment" do
    attachment = create_text
    folder = @tasks

    patch library_item_path(@library.slug, attachment.path, mode: "move"),
      params: {folder_id: folder.id}.to_json,
      headers: {"Content-Type" => "application/json", "Accept" => "text/vnd.turbo-stream.html"}

    assert_response :success
    assert_equal folder.id, attachment.item.reload.folder_id
  end

  test "a drop on the library root moves it there rather than failing" do
    attachment = create_text(name: "filed.py")
    attachment.item.update!(folder: @tasks)

    patch library_item_path(@library.slug, attachment.item.reload.path, mode: "move"),
      params: {folder_id: ""}.to_json,
      headers: {"Content-Type" => "application/json", "Accept" => "text/vnd.turbo-stream.html"}

    assert_response :success
    assert_nil attachment.item.reload.folder_id
  end

  # The other way: the Folder picker in the edit form's Properties, which
  # every other kind has too.
  test "the edit form offers the folder picker" do
    attachment = create_text

    get library_item_path(@library.slug, attachment.path, mode: "edit")

    assert_response :success
    assert_select "input[type=hidden][name='attachment[folder_id]']"
  end

  test "choosing a folder on the edit form moves it, in the same save as a rename" do
    attachment = create_text
    folder = @tasks

    patch library_item_path(@library.slug, attachment.path),
      params: {attachment: {name: "renamed.py", folder_id: folder.id}}

    item = attachment.item.reload
    assert_equal folder.id, item.folder_id
    assert_equal "renamed.py", item.name
  end

  # A save that says nothing about the folder leaves it where it is. The form
  # without the picker — a viewer's, a read-only library's — submits no folder_id
  # at all, and an absent key is not "the library root".
  test "a save with no folder_id in it does not move the file" do
    attachment = create_text
    attachment.item.update!(folder: @tasks)

    patch library_item_path(@library.slug, attachment.item.reload.path),
      params: {attachment: {body: "print('bye')\n"}}

    assert_equal @tasks.id, attachment.item.reload.folder_id
  end

  # ── Archiving ─────────────────────────────────────────────────────────────

  test "destroy archives the attachment, keeping its history" do
    attachment = create_attachment

    delete library_item_path(@library.slug, attachment.path)

    assert ContentItem.find(attachment.item.id).is_archived?
  end

  # ── Tabs ──────────────────────────────────────────────────────────────────

  test "show renders the tab shell — File, Version history" do
    attachment = create_attachment

    get library_item_path(@library.slug, attachment.path)

    assert_response :success
    assert_select "*", text: /File/
    assert_select "*", text: /Version history/
  end

  test "update saves the name and ignores a license, which only a folder sets" do
    attachment = create_text

    patch library_item_path(@library.slug, attachment.path), params: {
      attachment: {name: "renamed.py", license: "MIT"}
    }

    reloaded = Attachment.load(attachment.item.id)
    assert_equal "renamed.py", reloaded.name
    refute reloaded.item.current_payload.key?("license")
    assert_equal "None", reloaded.license
  end

  # ── Accepting ─────────────────────────────────────────────────────────────

  test "an attachment has no accept mode, even after an agent wrote it" do
    attachment = create_text
    AttachmentManager.update!(
      item_id: attachment.id, user: @admin, source: "mcp",
      io: StringIO.new("written by an agent"), byte_size: 19, content_type: "text/x-python"
    )

    patch library_item_path(@library.slug, attachment.path, mode: "accept")

    assert_response :not_found
  end
end
