# frozen_string_literal: true

require "test_helper"

# Every write the library's pages allow, as each host serves it: the New page
# of each kind and the forms behind it, creating, editing, renaming, moving,
# converting, archiving, uploading, rolling back and downloading. A member
# does each one; a viewer gets no form and is refused a forged request; and
# under a mirror nothing is written. A host's own additions are its own
# tests'.
class LibraryWritesTest < ActionDispatch::IntegrationTest
  # The header a page's fetches send (factorin_library/fetch_request.js),
  # which the move and the menu's actions answer as a stream.
  TURBO = {"Accept" => "text/vnd.turbo-stream.html, text/html, application/xhtml+xml"}.freeze

  # A library closed to writes, which is a host's to say (Library#read_only?):
  # here, the libraries named for the length of a test.
  module Closed
    mattr_accessor :ids, default: []

    def read_only? = Closed.ids.include?(id) || super
  end
  Library.prepend(Closed) unless Library <= Closed

  setup do
    @admin = create_user!("writer")
    @library = create_library!(name: "Writing room", owner: @admin)
    @shelf = create_folder!(library: @library, name: "Shelf")
    @note = create_note!(library: @library, folder: @shelf, name: "Plan.md", body: "First draft")
    @skill = create_skill!(library: @library, name: "tidy-notes", description: "Tidies notes")
  end

  def page(node, **) = LibraryPathBuilder.page_path(node, library: @library.slug, **)

  def items = ContentItem.active.where(library: @library)

  def upload_file(name, body, type = "text/markdown")
    Rack::Test::UploadedFile.new(StringIO.new(body), type, original_filename: name)
  end

  # ── The New page and the forms behind it ───────────────────────────────

  test "each kind's New page offers a drop zone and the way to start a blank one" do
    sign_in @admin

    %w[note prompt skill].each do |kind|
      get library_root_path(@library.slug, kind: kind, mode: :new, folder_id: @shelf.id)
      assert_response :success, "the #{kind} New page"
      assert_select "[data-controller~='upload-progress'] input[type=file][name='files[]']"
      assert_select "a[href*='form=create']"
    end

    get library_root_path(@library.slug, kind: "attachment", mode: :new)
    assert_response :success
    assert_select "[data-controller~='upload-progress'][data-upload-progress-max-file-size-value=?]",
      AttachmentManager.max_size.to_s

    get library_new_folder_path(@library.slug, folder_id: @shelf.id)
    assert_response :success
    assert_select "[data-upload-progress-directory-value]"
    assert_select "a[href*='form=mirror']"
  end

  test "the blank forms ask for a name, and a skill's file for a name and a place" do
    sign_in @admin

    get library_root_path(@library.slug, kind: "note", mode: :new, form: :create, folder_id: @shelf.id)
    assert_response :success
    assert_select "input[name='note[name]']"

    get library_root_path(@library.slug, kind: "prompt", mode: :new, form: :create)
    assert_select "input[name='prompt[name]']"

    get library_root_path(@library.slug, kind: "skill", mode: :new, form: :create)
    assert_select "input[name='skill[name]']"

    get library_new_folder_path(@library.slug, form: :create)
    assert_select "input[name='folder[name]']"

    get page(@skill, mode: :new_file, form: :create)
    assert_response :success
    assert_select "input[name='skill_file[filename]']"
    assert_select "input[name='skill_file[directory]']"
  end

  test "each edit page draws its form" do
    sign_in @admin
    prompt = create_prompt!(library: @library, name: "Summarize.md", body: "Summarize.")

    get page(@note, mode: :edit)
    assert_response :success
    assert_select "input[name='note[name]']"

    get page(prompt, mode: :edit)
    assert_response :success
    assert_select "input[name='prompt[name]']"

    get page(@shelf, mode: :edit)
    assert_response :success
    assert_select "input[name='folder[name]']"

    get page(@skill, mode: :edit)
    assert_response :success
    assert_select "input[name='skill[name]']"

    get page("#{@skill.path}/#{SkillMd::FILENAME}", mode: :edit)
    assert_response :success
  end

  # ── Making things ──────────────────────────────────────────────────────

  test "a member makes a note, a prompt, a folder and a skill" do
    sign_in @admin

    post library_root_path(@library.slug, kind: "note"), params: {note: {name: "Fresh.md", body: "Hello", folder_id: @shelf.id}}
    assert_response :redirect
    assert_equal @shelf.id, items.find_by(name: "Fresh.md").folder_id

    post library_root_path(@library.slug, kind: "prompt"), params: {prompt: {name: "Ask.md", body: "Ask nicely."}}
    assert_response :redirect
    assert_equal "prompt", items.find_by(name: "Ask.md").kind

    post library_folders_path(@library.slug), params: {folder: {name: "Boxes", folder_id: @shelf.id}}
    assert_response :redirect
    assert Folder.active.exists?(library: @library, parent: @shelf, name: "Boxes")

    post library_root_path(@library.slug, kind: "skill"),
      params: {skill: {name: "file-taxes", description: "Files the taxes", body: "Do it."}}
    assert_response :redirect
    assert Folder.active.exists?(library: @library, name: "file-taxes", kind: "skill")
  end

  test "a member uploads files, and a directory keeps its shape" do
    sign_in @admin

    post library_root_path(@library.slug, kind: "note", mode: :upload),
      params: {folder_id: @shelf.id, files: [upload_file("Dropped.md", "# Dropped")]}
    assert_response :redirect
    assert items.exists?(folder: @shelf, name: "Dropped.md", kind: "note")

    post library_upload_folder_path(@library.slug), params: {
      folder_id: @shelf.id,
      files: {"0" => {path: "drop-skill/SKILL.md", file: upload_file("SKILL.md", SkillMd.build(name: "drop-skill", description: "Dropped in", body: "Go."))},
              "1" => {path: "drop-skill/references/a.md", file: upload_file("a.md", "# A")}}
    }
    assert_response :redirect
    dropped = Folder.active.find_by!(library: @library, parent: @shelf, name: "drop-skill")
    assert_equal "skill", dropped.kind
    assert Folder.active.exists?(library: @library, parent: dropped, name: "references")
  end

  # ── Changing them ──────────────────────────────────────────────────────

  test "a member edits and renames a note, and its history grows" do
    sign_in @admin
    versions = @note.item.content_versions.count

    patch page(@note), params: {note: {name: "Plan v2.md", body: "Second draft"}}

    assert_response :redirect
    item = @note.item.reload
    assert_equal "Plan v2.md", item.name
    assert_equal @shelf.id, item.folder_id, "a save that names no folder leaves it where it is"
    assert_operator item.content_versions.count, :>, versions
    assert_includes Note.load(item.id).body, "Second draft"
  end

  test "a member moves a note and a folder" do
    sign_in @admin
    archive = create_folder!(library: @library, name: "Archive")

    patch page(@note, mode: :move), params: {folder_id: archive.id}, headers: TURBO
    assert_response :success
    assert_equal archive.id, @note.item.reload.folder_id

    patch library_move_folder_path(@library.slug, @shelf.id), params: {folder_id: archive.id}, headers: TURBO
    assert_response :success
    assert_equal archive.id, @shelf.reload.parent_id
  end

  test "a member converts a note to a prompt and back, and a skill to a folder and back" do
    sign_in @admin

    patch page(@note, mode: :convert), params: {kind: "prompt"}
    assert_response :redirect
    assert_equal "prompt", @note.item.reload.kind

    patch page(Prompt.load(@note.item.id), mode: :convert), params: {kind: "note"}
    assert_equal "note", @note.item.reload.kind

    patch library_convert_folder_path(@library.slug, @skill.id, kind: "folder")
    assert_response :redirect
    assert_nil @skill.reload.kind

    patch library_convert_folder_path(@library.slug, @skill.id, kind: "skill")
    assert_response :redirect
    assert_equal "skill", @skill.reload.kind
  end

  test "a member archives a note, and a folder with the grants under it" do
    sign_in @admin
    reader = create_user!("reader")
    grant = grant!(reader, @shelf)

    delete page(@note)
    assert_response :redirect
    assert @note.item.reload.is_archived

    delete library_folder_path(@library.slug, @shelf.id)
    assert_response :redirect
    assert @shelf.reload.is_archived
    assert_not LibraryGrant.exists?(grant.id)
  end

  test "a member rolls a note back to an earlier version and downloads it" do
    sign_in @admin
    NoteManager.update!(item_id: @note.id, user: @admin, body: "Second draft", source: "api")

    post library_rollback_content_item_version_path(library_slug: @library.slug,
      content_item_id: @note.item.id, version_number: 1)
    assert_response :redirect
    assert_includes Note.load(@note.item.id).body, "First draft"

    get page(@note, mode: :download)
    assert_response :success
    assert_includes response.body, "First draft"
  end

  # ── Refusals ───────────────────────────────────────────────────────────

  test "a viewer is offered no form and refused every forged write" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    sign_in viewer

    get library_root_path(@library.slug, kind: "note", mode: :new, form: :create)
    assert_select "input[name='note[name]']", count: 0

    get page(@note, mode: :edit)
    assert_select "input[name='note[name]']:not([readonly])", count: 0

    post library_root_path(@library.slug, kind: "note"), params: {note: {name: "Sneaky.md", body: "x"}}
    assert_response :not_found
    assert_not items.exists?(name: "Sneaky.md")

    patch page(@note), params: {note: {name: "Plan.md", body: "Overwritten"}}
    assert_response :not_found
    assert_includes Note.load(@note.item.id).body, "First draft"

    delete page(@note)
    assert_response :not_found
    assert_not @note.item.reload.is_archived
  end

  # An attachment's edit page edits for a member and draws no form for anyone
  # who cannot write the file. A viewer is refused the page outright
  # (GrantScoped#authorize_granted_write), and a member inside a mirror is
  # drawn it read-only: no Save, no name to type, no editor for a text file
  # and no drop zone to replace a binary one. The member's visit outside the
  # mirror is what makes each absence mean something.
  ATTACHMENT_SAVE = "button[type=submit][form=content_item_form]"
  ATTACHMENT_NAME = "input[name='attachment[name]']:not([readonly])"
  ATTACHMENT_EDITOR = "textarea[name='attachment[body]']:not([readonly])"
  ATTACHMENT_DROP = "input[type=file][name='attachment[file]']"
  ATTACHMENT_CONTROLS = [ATTACHMENT_SAVE, ATTACHMENT_NAME, ATTACHMENT_EDITOR, ATTACHMENT_DROP].freeze

  def text_and_binary_attachments
    [create_attachment!(library: @library, folder: @shelf, name: "notes.txt", bytes: "Plain text",
      content_type: "text/plain"),
      create_attachment!(library: @library, folder: @shelf)]
  end

  def assert_no_attachment_controls(attachment)
    ATTACHMENT_CONTROLS.each do |selector|
      assert_select selector, {count: 0}, "#{attachment.name}: #{selector}"
    end
  end

  test "a member's attachment edit page edits a text file and replaces a binary one" do
    text, binary = text_and_binary_attachments
    sign_in @admin

    get page(text, mode: :edit)
    assert_response :success
    [ATTACHMENT_SAVE, ATTACHMENT_NAME, ATTACHMENT_EDITOR].each { |selector| assert_select selector }

    get page(binary, mode: :edit)
    assert_response :success
    [ATTACHMENT_SAVE, ATTACHMENT_NAME, ATTACHMENT_DROP].each { |selector| assert_select selector }
  end

  test "a viewer opening an attachment's edit page is offered nothing to change" do
    attachments = text_and_binary_attachments
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    sign_in viewer

    attachments.each do |attachment|
      get page(attachment, mode: :edit)
      assert_response :not_found, attachment.name
      assert_no_attachment_controls(attachment)
    end
  end

  test "a member opening a mirrored attachment's edit page reads it with nothing to change" do
    attachments = text_and_binary_attachments
    @shelf.create_git_source!(source: "github", source_url: "https://github.com/acme/shelf",
      default_branch: "main", ref: "main")
    sign_in @admin

    attachments.each do |attachment|
      get page(attachment, mode: :edit)
      assert_response :success, attachment.name
      assert_no_attachment_controls(attachment)
    end
  end

  # The writes that are not a form's save, each forged by a viewer. Each is
  # refused by the service behind it (RoleGuard), and each action answers the
  # refusal its own way (a 404, a redirect with an alert, an error toast), so
  # what is held here is that nothing changed.
  test "a viewer is refused every upload, move, conversion, acceptance, rollback and skill file" do
    archive = create_folder!(library: @library, name: "Archive")
    NoteManager.update!(item_id: @note.id, user: @admin, body: "Second draft", source: "api")
    awaiting = ContentVersionImporter.call(content_item: @note.item, payload: {"body" => "An agent's draft"},
      user: @admin, source: "mcp")
    assert awaiting.awaiting_acceptance?
    body = Note.load(@note.item.id).body

    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    sign_in viewer

    post library_root_path(@library.slug, kind: "note", mode: :upload),
      params: {folder_id: @shelf.id, files: [upload_file("Dropped.md", "# Dropped")]}
    assert_not items.exists?(name: "Dropped.md")

    post library_upload_folder_path(@library.slug), params: {
      folder_id: @shelf.id,
      files: {"0" => {path: "drop-skill/SKILL.md", file: upload_file("SKILL.md", SkillMd.build(name: "drop-skill", description: "Dropped in", body: "Go."))}}
    }
    assert_not Folder.active.exists?(library: @library, name: "drop-skill")
    assert_not items.exists?(name: "SKILL.md", folder: @shelf)

    patch page(@note, mode: :move), params: {folder_id: archive.id}, headers: TURBO
    assert_equal @shelf.id, @note.item.reload.folder_id

    patch library_move_folder_path(@library.slug, @shelf.id), params: {folder_id: archive.id}, headers: TURBO
    assert_nil @shelf.reload.parent_id

    patch page(@note, mode: :convert), params: {kind: "prompt"}
    assert_equal "note", @note.item.reload.kind

    patch library_convert_folder_path(@library.slug, @skill.id, kind: "folder")
    assert_equal "skill", @skill.reload.kind

    patch page(@note, mode: :accept)
    assert awaiting.reload.awaiting_acceptance?

    post library_rollback_content_item_version_path(library_slug: @library.slug,
      content_item_id: @note.item.id, version_number: 1)
    assert_equal body, Note.load(@note.item.id).body

    post page(@skill, mode: :create_file),
      params: {skill_file: {directory: "references/", filename: "notes.md", body: "# Notes"}}
    assert_not items.exists?(name: "notes.md")
    assert_not Folder.active.exists?(library: @library, parent: @skill, name: "references")
  end

  test "nothing under a mirror is written from a page" do
    mirror = create_folder!(library: @library, name: "upstream")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/upstream",
      default_branch: "main", ref: "main")
    mirrored = NoteManager.create!(library: @library, folder: mirror, name: "README.md", body: "Upstream",
      user: @admin, source: "git", from_git_sync: true)
    sign_in @admin

    patch page(mirrored), params: {note: {name: "README.md", body: "Local edit"}}
    assert_not response.successful?
    assert_includes Note.load(mirrored.id).body, "Upstream"

    delete page(mirrored), headers: TURBO
    assert_not response.successful?
    assert_not mirrored.item.reload.is_archived

    post library_root_path(@library.slug, kind: "note"), params: {note: {name: "Inside.md", body: "x", folder_id: mirror.id}}
    assert_not items.exists?(name: "Inside.md")
  end

  # A form is replaced by the page that says why, in the host's words: 403
  # with the closed library's reason by default, or whatever the host answers
  # (ReadOnlyGuard#refuse_read_only_write).
  test "a closed library draws no form and is refused a write" do
    Closed.ids = [@library.id]
    sign_in @admin

    get library_root_path(@library.slug, kind: "note", mode: :new, form: :create)
    assert_includes [402, 403], response.status
    assert_select "input[name='note[name]']", count: 0

    post library_root_path(@library.slug, kind: "note"), params: {note: {name: "Closed.md", body: "x"}}
    assert_not items.exists?(name: "Closed.md")
  ensure
    Closed.ids = []
  end
end
