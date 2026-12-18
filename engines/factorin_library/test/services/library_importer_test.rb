# frozen_string_literal: true

require "test_helper"
require "zip"

# A library's export brought into a library (LibraryImporter): the files at
# their paths, prompts as prompts, and each mirror added again from its
# record and synced rather than copied.
class LibraryImporterTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = create_user!("owner")
    @source = create_library!(name: "On the server", owner: @user)
    @library = create_library!(name: "In the cloud", owner: @user)
  end

  def import(archive, library: @library, user: @user)
    LibraryImporter.call(library: library, archive: StringIO.new(archive), user: user)
  end

  def export = LibraryExporter.new(library: @source).call

  def item(path, library: @library)
    *dirs, name = path.split("/")
    folder = dirs.reduce(nil) { |above, segment| library.folders.active.find_by!(parent_id: above&.id, name: segment) }
    library.content_items.active.find_by(folder_id: folder&.id, name: name)
  end

  test "files land at their paths, a prompt as a prompt and an attachment as its bytes" do
    notes = create_folder!(library: @source, name: "Notes")
    create_note!(library: @source, folder: notes, name: "Plan.md", body: "Ship it")
    create_prompt!(library: @source, folder: notes, name: "Brief.md", body: "Write the brief")
    create_note!(library: @source, name: "Top.md", body: "At the root")
    create_attachment!(library: @source, name: "logo.png", bytes: sample_png)

    result = import(export)

    assert_empty result.errors
    assert_equal "note", item("Notes/Plan.md").kind
    assert_equal "prompt", item("Notes/Brief.md").kind
    assert_equal "note", item("Top.md").kind
    assert_equal "attachment", item("logo.png").kind
    assert_equal sample_png.b, ContentBytes.render(kind: "attachment", payload: item("logo.png").current_payload).b
    assert_includes item("Notes/Plan.md").current_payload["body"], "Ship it"
  end

  test "a mirror is added again from its record and synced, and its files are not copied" do
    mirror = create_folder!(library: @source, name: "Docs", parent: create_folder!(library: @source, name: "Work"))
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "v2",
      source_path: "guides", auto_sync: true)
    # A file the sync wrote, which the export leaves to the repository.
    create_note!(library: @source, folder: mirror, name: "Guide.md", body: "From the repository", from_git_sync: true)

    result = nil
    assert_enqueued_jobs 1, only: SyncFolderJob do
      result = import(export)
    end

    assert_equal ["Work/Docs"], result.mirrors
    work = @library.folders.active.find_by!(parent_id: nil, name: "Work")
    docs = work.children.active.find_by!(name: "Docs")
    assert docs.mirror?
    assert_equal ["https://github.com/acme/docs", "v2", "guides", true],
      [docs.git_source.source_url, docs.ref, docs.git_source.subtree_path, docs.git_source.auto_sync?]
    assert_empty docs.content_items.active, "the mirror's files come from its sync, not the archive"
  end

  test "an import is additive: a file already here gets a new version, nothing is removed" do
    create_note!(library: @source, folder: create_folder!(library: @source, name: "Notes"), name: "Plan.md", body: "Newer")
    here = create_folder!(library: @library, name: "Notes")
    create_note!(library: @library, folder: here, name: "Plan.md", body: "Older")
    create_note!(library: @library, folder: here, name: "Mine.md", body: "Stays")

    result = import(export)

    assert_equal ["Notes/Plan.md"], result.updated
    assert_includes item("Notes/Plan.md").current_payload["body"], "Newer"
    assert item("Notes/Mine.md")
  end

  test "a ZIP without the manifest is not a library export" do
    plain = Zip::OutputStream.write_buffer do |zip|
      zip.put_next_entry("Notes/a.md")
      zip.write("A")
    end.string

    assert_raises(LibraryImporter::Error) { import(plain) }
    assert_empty @library.folders.active
  end

  # The library's directory is the one the staged archive holds, never a
  # name the archive gives: a manifest at `../` names the directory above the
  # staging one, which is every other upload's.
  test "a manifest that steps outside the archive is not a library export" do
    beside = File.join(Dir.tmpdir, "library-import-escape-#{SecureRandom.hex(4)}")
    FileUtils.mkdir_p(beside)
    File.write(File.join(beside, "Theirs.md"), "Somebody else's")
    manifest = {format: LibraryExporter::FORMAT, mirrors: [{path: File.basename(beside), repository: "https://github.com/acme/x"}]}
    climbing = Zip::OutputStream.write_buffer do |zip|
      zip.put_next_entry("../#{LibraryExporter::MANIFEST}")
      zip.write(manifest.to_json)
    end.string

    assert_raises(LibraryImporter::Error) { import(climbing) }
    assert File.exist?(File.join(beside, "Theirs.md")), "nothing outside the staged archive is touched"
    assert_empty @library.folders.active
    assert_not @library.content_items.active.exists?(name: "Theirs.md")
  ensure
    FileUtils.rm_rf(beside)
  end

  test "a ZIP holding something beside the library's directory is not a library export" do
    create_note!(library: @source, name: "Kept.md", body: "Kept")
    archive = export
    padded = Zip::OutputStream.write_buffer do |zip|
      Zip::File.open_buffer(StringIO.new(archive)) do |source|
        source.each do |entry|
          zip.put_next_entry(entry.name)
          zip.write(entry.get_input_stream.read)
        end
      end
      zip.put_next_entry("Other/a.md")
      zip.write("A")
    end.string

    assert_raises(LibraryImporter::Error) { import(padded) }
    assert_not @library.content_items.active.exists?(name: "Kept.md")
  end

  test "a library of mirrors alone, whose export holds no file, brings its mirrors" do
    create_folder!(library: @source, name: "Docs")
      .create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "main")

    result = import(export)

    assert_equal ["Docs"], result.mirrors
    assert @library.folders.active.find_by!(name: "Docs").mirror?
  end

  # A library is many folders, so its archive is staged under the import's
  # own count rather than one folder upload's.
  test "a library holds more files than one folder upload may" do
    assert_operator LibraryImporter::MAX_FILES, :>, FolderUploader::MAX_FILES
    large = Zip::OutputStream.write_buffer do |zip|
      (FolderUploader::MAX_FILES + 1).times { |n| zip.put_next_entry("vault/Notes/#{n}.txt") }
    end.string
    files = [{path: "library.zip", file: StringIO.new(large)}]

    Dir.mktmpdir do |directory|
      assert_raises(FolderUploader::LimitError) { FolderUploader.stage!(files, directory: directory) }
    end
    Dir.mktmpdir do |directory|
      FolderUploader.stage!(files, directory: directory, max_files: LibraryImporter::MAX_FILES)
      assert_equal FolderUploader::MAX_FILES + 1, Dir.children(File.join(directory, "vault/Notes")).size
    end
  end

  test "a mirror's path that steps outside the library is refused, and the rest imported" do
    create_note!(library: @source, name: "Kept.md", body: "Kept")
    archive = export
    tampered = Zip::OutputStream.write_buffer do |zip|
      Zip::File.open_buffer(StringIO.new(archive)) do |source|
        source.each do |entry|
          next if entry.directory?

          bytes = entry.get_input_stream.read
          if entry.name.end_with?(LibraryExporter::MANIFEST)
            manifest = JSON.parse(bytes)
            manifest["mirrors"] = [{"path" => "../escape", "repository" => "https://github.com/acme/x", "ref" => "main"}]
            bytes = manifest.to_json
          end
          zip.put_next_entry(entry.name)
          zip.write(bytes)
        end
      end
    end.string

    result = import(tampered)

    assert_empty result.mirrors
    assert result.errors.key?("../escape")
    assert item("Kept.md")
  end

  test "a person whose role does not write is refused" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")

    assert_raises(SecurityError) { import(export, user: viewer) }
  end
end
