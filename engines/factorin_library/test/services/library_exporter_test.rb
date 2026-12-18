require "test_helper"
require "zip"

class LibraryExporterTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Library exports", owner: @user)
  end

  test "exports the whole library, mirroring the folder tree" do
    create_prompt!(library: @library, name: "root-prompt.md", body: "Root prompt body")

    notes = create_folder!(library: @library, name: "notes")
    create_note!(library: @library, folder: notes, name: "doc.md", body: "Nested doc body")

    SkillManager.create!(
      library: @library,
      name: "My Skill",
      description: "A test skill",
      body: "Skill body text",
      user: @user
    )

    zip_bytes = LibraryExporter.new(library: @library).call
    contents = extract_zip_file_contents(zip_bytes)

    # What this asserts is that the tree is mirrored: each file under the
    # folder chain it actually sits in.
    assert_includes contents.keys, "#{@library.slug}/my-skill/SKILL.md"
    assert_includes contents.keys, "#{@library.slug}/notes/doc.md"
    assert_includes contents.keys, "#{@library.slug}/root-prompt.md"

    assert_includes contents["#{@library.slug}/root-prompt.md"], "Root prompt body"
    assert_includes contents["#{@library.slug}/notes/doc.md"], "Nested doc body"
    assert_includes contents["#{@library.slug}/my-skill/SKILL.md"], "Skill body text"
  end

  # A library as each host makes one, with nothing written to it yet: the
  # manifest and nothing else.
  test "handles an empty library" do
    zip_bytes = LibraryExporter.new(library: @library).call
    assert zip_bytes.present?

    entries = extract_zip_entries(zip_bytes)
    assert_equal ["#{@library.slug}/#{LibraryExporter::MANIFEST}"], entries
  end

  # What the files cannot say: which folders were mirrors, of what, and which
  # markdown files are prompts. A mirror's files stay out of the archive: its
  # repository has them, and an import syncs them from there.
  test "the manifest records each mirror and each prompt" do
    work = create_folder!(library: @library, name: "Work")
    mirror = create_folder!(library: @library, name: "Docs", parent: work)
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "v2",
      source_path: "/guides/", auto_sync: true)
    create_prompt!(library: @library, folder: work, name: "Brief.md", body: "Write it")
    create_note!(library: @library, folder: mirror, name: "Guide.md", body: "From the repository", from_git_sync: true)

    contents = extract_zip_file_contents(LibraryExporter.new(library: @library).call)
    assert_empty contents.keys.grep(%r{/Work/Docs/})
    manifest = JSON.parse(contents.fetch("#{@library.slug}/#{LibraryExporter::MANIFEST}"))

    assert_equal LibraryExporter::FORMAT, manifest["format"]
    assert_equal({"name" => @library.name, "slug" => @library.slug}, manifest["library"])
    mirror = {
      "path" => "Work/Docs",
      "repository" => "https://github.com/acme/docs",
      "ref" => "v2",
      "source_path" => "guides",
      "auto_sync" => true
    }
    assert_equal [mirror], manifest["mirrors"]
    assert_equal ["Work/Brief.md"], manifest["prompts"]
  end

  test "an archived file and an archived folder stay out of the archive" do
    create_note!(library: @library, name: "kept.md", body: "Kept")
    gone = create_note!(library: @library, name: "gone.md", body: "Gone")
    NoteManager.archive!(item_id: gone.id, user: @user)
    old = create_folder!(library: @library, name: "old")
    create_note!(library: @library, folder: old, name: "inside.md", body: "Inside")
    FolderManager.archive!(folder_id: old.id, user: @user)

    entries = extract_zip_entries(LibraryExporter.new(library: @library).call)

    assert_includes entries, "#{@library.slug}/kept.md"
    assert_not_includes entries, "#{@library.slug}/gone.md"
    assert_empty entries.grep(%r{\A#{Regexp.escape(@library.slug)}/old/})
  end

  test "continues exporting other items if one item's render fails" do
    create_note!(library: @library, name: "good.md", body: "Good body")
    bad = create_note!(library: @library, name: "bad.md", body: "Bad body")

    real_renderer = ContentItemRenderer.new
    fake_renderer = Object.new
    fake_renderer.define_singleton_method(:render) do |item|
      raise "boom" if item.id == bad.id
      real_renderer.render(item)
    end

    zip_bytes = ContentItemRenderer.stub(:new, fake_renderer) do
      LibraryExporter.new(library: @library).call
    end
    contents = extract_zip_file_contents(zip_bytes)

    assert contents.key?("#{@library.slug}/good.md")
    refute contents.key?("#{@library.slug}/bad.md")
    assert_includes contents["#{@library.slug}/good.md"], "Good body"
  end

  # ── Attachments ───────────────────────────────────────────────────────────
  #
  # ContentItemRenderer does not read payload["body"] for an attachment: its
  # payload holds an AttachmentPointer into object storage and no body at all.
  # Read that way, every attachment in an export would be an empty file — a
  # 0 KB PNG that looks like a successful export until somebody opens it.

  # Built here rather than taken from sample_png: these
  # bytes include every value 0-255, so they are invalid UTF-8 in several
  # places, which is the property under test.
  def binary_bytes
    "\x89PNG\r\n\x1a\n".b + (0..255).to_a.pack("C*")
  end

  test "an attachment exports its bytes, not an empty file" do
    bytes = binary_bytes
    create_attachment!(library: @library, name: "diagram.png", bytes: bytes)

    contents = extract_zip_file_contents(LibraryExporter.new(library: @library).call)
    exported = contents["#{@library.slug}/diagram.png"]

    assert_not_nil exported, "the attachment is missing from the archive entirely"
    assert_equal bytes.bytesize, exported.bytesize
    assert_equal bytes.b, exported.b, "the bytes came back changed"
  end

  # The text conventions the markdown kinds get — frontmatter, a trailing
  # newline, a UTF-8 re-encode — would each corrupt a PNG. The re-encode is the
  # dangerous one: `invalid: :replace` rewrites every byte it cannot read as
  # UTF-8 into U+FFFD, so the file stays plausible-looking and is unopenable.
  #
  # Size and signature say it properly; a trailing-newline check would not.
  test "an attachment is not re-encoded as text" do
    bytes = binary_bytes
    create_attachment!(library: @library, name: "diagram.png", bytes: bytes)

    exported = extract_zip_file_contents(LibraryExporter.new(library: @library).call)
      .fetch("#{@library.slug}/diagram.png")

    assert exported.b.start_with?("\x89PNG".b), "the PNG signature did not survive"
    assert_equal bytes.bytesize, exported.bytesize,
      "a UTF-8 replacement character changes the byte count"
    assert_not_includes exported.b, "\xEF\xBF\xBD".b, "bytes were replaced with U+FFFD"
  end

  test "a text attachment exports as itself, with nothing added" do
    create_attachment!(library: @library, name: "script.py",
      bytes: "print('hi')\n", content_type: "text/x-python")

    exported = extract_zip_file_contents(LibraryExporter.new(library: @library).call)
      .fetch("#{@library.slug}/script.py")

    assert_equal "print('hi')\n", exported
  end

  # A note renders through the markdown path — the renderer only branches on
  # ContentKind#body_in_payload?.
  test "the markdown kinds are unchanged" do
    create_note!(library: @library, name: "plain.md", body: "Just a body")

    exported = extract_zip_file_contents(LibraryExporter.new(library: @library).call)
      .fetch("#{@library.slug}/plain.md")

    assert_equal "Just a body\n", exported
  end

  private

  def extract_zip_entries(zip_bytes)
    entries = []
    Zip::File.open_buffer(zip_bytes) { |zip| zip.each { |e| entries << e.name } }
    entries
  end

  def extract_zip_file_contents(zip_bytes)
    contents = {}
    Zip::File.open_buffer(zip_bytes) do |zip|
      zip.each do |entry|
        next if entry.directory?
        contents[entry.name] = entry.get_input_stream.read
      end
    end
    contents
  end
end
