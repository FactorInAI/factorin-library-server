# frozen_string_literal: true

require "test_helper"
require "zip"

# A directory a person uploaded, kept in shape: folders as folders, files as
# files, a folder holding SKILL.md as a skill. Paths arrive beside their files
# because an upload's filename is only its basename.
class FolderUploaderTest < ActiveSupport::TestCase
  # An upload as a host's request hands one over: bytes to read, and the
  # basename the file had.
  class Upload < StringIO
    attr_reader :original_filename

    def initialize(bytes, original_filename)
      super(bytes)
      @original_filename = original_filename
    end
  end

  # Request parameters as a host hands them over: the indexed form, behind
  # `to_unsafe_h`.
  class Params
    def initialize(hash) = @hash = hash

    def [](key)
      value = @hash[key]
      value.is_a?(Hash) ? Params.new(value) : value
    end

    def to_unsafe_h = @hash
  end

  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Uploads", owner: @user)
    @folder = create_folder!(library: @library, name: "inbox")
  end

  def entry(path, bytes)
    {path: path, file: StringIO.new(bytes)}
  end

  def upload(files, folder: @folder)
    FolderUploader.call(library: @library, folder: folder, files: files, user: @user)
  end

  def item(path, root: @folder)
    *dirs, name = path.split("/")
    node = dirs.reduce(root) { |f, seg| f.children.find_by!(name: seg) }
    node.content_items.find_by(name: name)
  end

  test "keeps the directory's shape: folders as folders, markdown as notes, the rest as attachments" do
    result = upload([entry("notes/a.md", "# A\n"), entry("notes/img/logo.png", "\x89PNG".b), entry("run.sh", "echo\n")])

    assert_equal %w[notes/a.md notes/img/logo.png run.sh], result.created.sort
    assert_empty result.errors
    assert_equal "note", item("notes/a.md").kind
    assert_equal "attachment", item("notes/img/logo.png").kind
    assert_equal "upload", item("run.sh").current_version.source
  end

  test "is additive: what is already in the folder stays" do
    NoteManager.create!(library: @library, folder: @folder, name: "keep.md", user: @user, body: "keep", source: "editor")
    upload([entry("new.md", "new")])

    assert item("keep.md")
    assert item("new.md")
  end

  test "is idempotent by content: the same directory twice writes no second version" do
    upload([entry("a.md", "# A\n")])
    result = upload([entry("a.md", "# A\n")])

    assert_not result.changed?
    assert_equal 1, item("a.md").versions.count
  end

  test "a directory holding a SKILL.md becomes a skill; one inside it does not" do
    upload([
      entry("web-perf/SKILL.md", "---\nname: web-perf\ndescription: Speed.\n---\nBody\n"),
      entry("web-perf/nested/SKILL.md", "---\nname: nested\ndescription: No.\n---\n"),
      entry("plain/readme.md", "hi")
    ])

    assert @folder.children.find_by!(name: "web-perf").skill?
    assert_not @folder.children.find_by!(name: "web-perf").children.find_by!(name: "nested").skill?
    assert_not @folder.children.find_by!(name: "plain").skill?
  end

  test "a SKILL.md at the top makes the destination itself the skill" do
    upload([entry("SKILL.md", "---\nname: inbox\ndescription: The folder.\n---\n")])
    assert @folder.reload.skill?
  end

  test "bad paths are row-level errors and the rest of the tree lands" do
    result = upload([
      entry("../escape.md", "x"), entry("/abs.md", "x"), entry("a//b.md", "x"),
      entry("a/./b.md", "x"), entry("ok.md", "fine")
    ])

    assert_equal ["ok.md"], result.created
    assert_equal 4, result.errors.size
    assert_match(/outside the folder/, result.errors["../escape.md"])
    assert_match(/absolute/, result.errors["/abs.md"])
  end

  test "backslashes are separators, and a blank path falls back to the filename" do
    file = uploaded("loose.md", "x")
    result = upload([entry("win\\style.md", "x"), {path: "", file: file}])

    assert_equal %w[loose.md win/style.md], result.created.sort
  end

  test "too deep a path is refused" do
    deep = (["d"] * (FolderUploader::MAX_DEPTH + 1)).join("/") + "/f.md"
    result = upload([entry(deep, "x")])
    assert_match(/levels deep/, result.errors[deep])
  end

  test "too many files refuses the whole batch" do
    files = (0..FolderUploader::MAX_FILES).map { |i| entry("f#{i}.md", "x") }
    assert_raises(FolderUploader::LimitError) { upload(files) }
  end

  # The cap on the whole upload is the configured one, read on each call, and
  # a ZIP answers to it by what it unpacks to.
  test "an upload over the configured total is refused whole, loose or zipped" do
    with_folder_upload_max(10) do
      error = assert_raises(FolderUploader::LimitError) { upload([entry("a.md", "12345678"), entry("b.md", "12345678")]) }
      assert_match(/in total/, error.message)
      assert_raises(FolderUploader::LimitError) { upload([zip_entry("refs.zip", "refs/a.md" => "0" * 64)]) }
      assert_empty upload([entry("ok.md", "12345678")]).errors
    end
    assert_nil item("a.md")
  end

  def with_folder_upload_max(bytes)
    original = FactorinLibrary.config.folder_upload_max_bytes
    FactorinLibrary.config.folder_upload_max_bytes = bytes
    yield
  ensure
    FactorinLibrary.config.folder_upload_max_bytes = original
  end

  # The browser sends fifty files per request, and a batch is not a transaction:
  # batch one's SKILL.md made the folder a skill, which kebab-cased its name,
  # while batch two still says what the directory on disk says.
  test "a second batch of the same directory lands in the folder the first made" do
    upload([entry("My Skill/SKILL.md", "---\nname: my-skill\ndescription: Does it.\n---\nBody\n")])
    result = upload([entry("My Skill/references/notes.md", "# Notes\n")])

    assert_equal 1, @folder.children.active.count
    skill = @folder.children.active.sole
    assert_equal "my-skill", skill.name
    assert skill.skill?
    assert_equal ["my-skill/references/notes.md"], result.created
    assert_equal skill, result.folder
    assert skill.children.find_by!(name: "references").content_items.exists?(name: "notes.md")
  end

  # ── A ZIP on its own ────────────────────────────────────────────────────────
  #
  # A folder that traveled in one part, so it is unpacked rather than stored.

  def zip_entry(name, entries)
    buffer = Zip::OutputStream.write_buffer do |zip|
      entries.each do |path, bytes|
        zip.put_next_entry(path)
        zip.write(bytes)
      end
    end
    {path: name, file: StringIO.new(buffer.string)}
  end

  test "a lone ZIP is unpacked into the shape it holds" do
    result = upload([zip_entry("refs.zip", "refs/a.md" => "# A\n", "refs/img/logo.png" => "\x89PNG".b)])

    assert_equal %w[refs/a.md refs/img/logo.png], result.created.sort
    assert_equal "note", item("refs/a.md").kind
    assert_equal "attachment", item("refs/img/logo.png").kind
  end

  test "a ZIP holding a SKILL.md unpacks to a skill" do
    upload([zip_entry("web-perf.zip", "web-perf/SKILL.md" => "---\nname: web-perf\ndescription: Speed.\n---\nBody\n")])

    assert @folder.children.find_by!(name: "web-perf").skill?
  end

  # An attachment that happens to be an archive is a thing people keep, so only
  # an upload that is nothing but the ZIP is taken as a folder.
  test "a ZIP beside other files is stored as a file" do
    result = upload([zip_entry("bundle.zip", "a.md" => "x"), entry("readme.md", "hi")])

    assert_equal %w[bundle.zip readme.md], result.created.sort
    assert_equal "attachment", item("bundle.zip").kind
  end

  test "a ZIP entry that steps outside the tree is a row error and the rest lands" do
    result = upload([zip_entry("refs.zip", "refs/a.md" => "# A\n", "../escape.md" => "no")])

    assert_equal ["refs/a.md"], result.created
    assert_match(/steps outside/, result.errors["../escape.md"])
  end

  test "a ZIP that is not a ZIP says so rather than raising something internal" do
    error = assert_raises(FolderUploader::Error) { upload([{path: "broken.zip", file: StringIO.new("not a zip")}]) }
    assert_match(/could not be read/, error.message)
  end

  test "nothing to upload is an argument error" do
    assert_raises(ArgumentError) { upload([]) }
  end

  test "a mirror is refused before anything is written" do
    @folder.create_git_source!(source: "github", source_url: "https://github.com/org/tree", default_branch: "main")
    assert_raises(FolderUploader::ReadOnlyError) { upload([entry("a.md", "x")]) }
    assert_nil item("a.md")
  end

  # Folders and files dropped together land together: a loose file at the
  # root is a root file, a note when it is markdown and an attachment else.
  test "at the library root each top-level directory becomes a root folder, and each loose file a root file" do
    result = upload([entry("refs/a.md", "x"), entry("loose.md", "y"), entry("photo.png", "\x89PNG")], folder: nil)

    refs = @library.folders.find_by!(parent_id: nil, name: "refs")
    assert_equal ["loose.md", "photo.png", "refs/a.md"], result.created.sort
    assert_empty result.errors
    assert item("a.md", root: refs)
    loose = @library.content_items.find_by!(folder_id: nil, name: "loose.md")
    assert_equal "note", loose.kind
    assert_equal "y", loose.current_payload["body"].chomp
    assert_equal "attachment", @library.content_items.find_by!(folder_id: nil, name: "photo.png").kind
  end

  test "a loose file at the root is updated when it changed, and left alone when it did not" do
    upload([entry("loose.md", "first")], folder: nil)

    same = upload([entry("loose.md", "first")], folder: nil)
    assert_empty same.created + same.updated

    changed = upload([entry("loose.md", "second")], folder: nil)
    assert_equal ["loose.md"], changed.updated
    assert_equal "second", @library.content_items.find_by!(folder_id: nil, name: "loose.md").current_payload["body"].chomp
  end

  test "a loose file at the root is refused when a root file of another kind has its name" do
    upload([entry("thing.md", "x")], folder: nil)
    @library.content_items.find_by!(name: "thing.md").update_columns(kind: "attachment")

    result = upload([entry("thing.md", "y")], folder: nil)

    assert_match(/another kind/, result.errors["thing.md"])
  end

  # A file refused part way through its write leaves nothing behind, at the
  # root and in a folder alike, and the files beside it still land.
  test "an attachment too large leaves no row behind, at the root or in a folder" do
    before = FactorinLibrary.config.attachment_max_bytes
    FactorinLibrary.config.attachment_max_bytes = 10
    result = upload([entry("big.png", "x" * 20), entry("ok.md", "fine"), entry("refs/big.bin", "y" * 20)], folder: nil)

    assert_match(/exceeds/, result.errors["big.png"])
    assert_match(/exceeds/, result.errors["refs/big.bin"])
    assert_not ContentItem.exists?(library: @library, name: "big.png")
    assert_not ContentItem.exists?(library: @library, name: "big.bin")
    assert ContentItem.exists?(library: @library, folder_id: nil, name: "ok.md")
  ensure
    FactorinLibrary.config.attachment_max_bytes = before
  end

  # A staged upload's etag is not a content hash, so the stored bytes decide.
  test "a root attachment whose etag is no hash is left alone when its bytes are the same" do
    upload([entry("photo.png", "PNGBYTES")], folder: nil)
    photo = @library.content_items.find_by!(folder_id: nil, name: "photo.png")
    version = photo.current_version
    version.update_columns(payload: version.payload.merge("file" => version.payload["file"].merge("etag" => "s3:8")))

    result = upload([entry("photo.png", "PNGBYTES")], folder: nil)

    assert_empty result.created + result.updated
  end

  test "at the library root an existing folder of the same name is added to" do
    upload([entry("refs/a.md", "x")], folder: nil)
    upload([entry("refs/b.md", "y")], folder: nil)

    assert_equal 1, @library.folders.where(parent_id: nil, name: "refs").count
    assert_equal 2, @library.folders.find_by!(parent_id: nil, name: "refs").content_items.count
  end

  # ── What the batch says it did ──────────────────────────────────────────────
  #
  # The sentences are the result's own, so a directory upload that failed on
  # 300 files does not hand its caller all 300 to show.

  test "a result with nothing in it says so rather than saying nothing" do
    assert_equal "Nothing new to add.", FolderUploader::Result.new(created: [], updated: [], errors: {}).notice
  end

  test "the notice counts what landed and what was replaced" do
    result = FolderUploader::Result.new(created: %w[a b], updated: %w[c], errors: {})

    assert_equal "Added 2 files, updated 1.", result.notice
  end

  test "one file is a file, not files" do
    result = FolderUploader::Result.new(created: %w[a], updated: [], errors: {})

    assert_equal "Added 1 file.", result.notice
  end

  test "no errors means no alert at all" do
    assert_nil FolderUploader::Result.new(created: [], updated: [], errors: {}).alert
  end

  test "the alert names three files and counts the rest" do
    errors = (1..10).to_h { |i| ["file#{i}.md", "too big"] }

    alert = FolderUploader::Result.new(created: [], updated: [], errors: errors).alert

    assert_includes alert, "file1.md: too big"
    assert_includes alert, "And 7 more."
    assert_not_includes alert, "file9.md"
  end

  test "a message that already names its file is not made to name it twice" do
    errors = {"notes.md" => "notes.md is not valid markdown"}

    assert_equal "notes.md is not valid markdown",
      FolderUploader::Result.new(created: [], updated: [], errors: errors).alert
  end

  # ── Reading the multipart form ──────────────────────────────────────────────

  test "entries pair each file with the path traveling beside it" do
    params = Params.new(files: {"0" => {path: "docs/a.md", file: uploaded("a.md")}})

    entries = FolderUploader.entries_from(params)

    assert_equal ["docs/a.md"], entries.map { |e| e[:path] }
  end

  test "an entry with no bytes is dropped rather than uploaded empty" do
    params = Params.new(files: {"0" => {path: "docs/a.md"}, "1" => {path: "docs/b.md", file: uploaded("b.md")}})

    assert_equal ["docs/b.md"], FolderUploader.entries_from(params).map { |e| e[:path] }
  end

  test "a plain list of entries is read as it is" do
    entries = FolderUploader.entries_from(files: [{"path" => "docs/a.md", "file" => uploaded("a.md")}])

    assert_equal ["docs/a.md"], entries.map { |e| e[:path] }
  end

  test "no files at all is an empty list, not a crash" do
    assert_empty FolderUploader.entries_from(Params.new({}))
  end

  # ── When each file was written ──────────────────────────────────────────

  test "a file keeps the modified time its upload sent as when it was written" do
    written = Time.utc(2021, 3, 3, 12)
    upload([entry("old.md", "# Old\n").merge(modified: written), entry("new.md", "# New\n")])

    old = item("old.md")
    assert_equal written, old.written_at
    assert_equal written, old.current_version.written_at
    assert_nil item("new.md").written_at, "nothing older is known, so arrival stands"
  end

  test "the browser's modified time is read from the upload's parameters" do
    file = uploaded("a.md")
    entries = FolderUploader.entries_from(Params.new({files: {"0" => {path: "a.md", file: file, modified: "1614772800000"}}}))

    assert_equal Time.utc(2021, 3, 3, 12), entries.first[:modified].utc
  end

  test "a ZIP's entry times are kept, unless every entry carries the same one" do
    upload([dated_zip("dated.zip", "dated/a.md" => Zip::DOSTime.new(2020, 5, 1), "dated/b.md" => Zip::DOSTime.new(2022, 7, 1))])
    assert_equal 2020, item("dated/a.md").written_at.year
    assert_equal 2022, item("dated/b.md").written_at.year

    stamped = Zip::DOSTime.new(2019, 1, 1)
    upload([dated_zip("same.zip", "same/a.md" => stamped, "same/b.md" => stamped)])
    assert_nil item("same/a.md").written_at
  end

  # A ZIP of markdown files, each entry carrying the time given.
  def dated_zip(name, times)
    buffer = Zip::OutputStream.write_buffer do |zip|
      times.each do |path, time|
        zip.put_next_entry(Zip::Entry.new("", path, time: time))
        zip.write("# #{path}\n")
      end
    end
    {path: name, file: StringIO.new(buffer.string)}
  end

  def uploaded(name, bytes = "# hi") = Upload.new(bytes, name)
end
