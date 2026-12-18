# frozen_string_literal: true

require "test_helper"
require "zip"

# One skill a person uploaded: the folder it lives in, or a ZIP of that folder.
# Both arrive as the same list of files paired with the paths they had on disk.
class SkillImporterTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Skills", owner: @user)
  end

  def entry(path, bytes)
    {path: path, file: StringIO.new(bytes)}
  end

  def skill_md(name, description: "Does a thing.")
    "---\nname: #{name}\ndescription: #{description}\n---\nBody\n"
  end

  def zip_entry(name, entries)
    buffer = Zip::OutputStream.write_buffer do |zip|
      entries.each do |path, bytes|
        zip.put_next_entry(path)
        zip.write(bytes)
      end
    end
    {path: name, file: StringIO.new(buffer.string)}
  end

  def import(files, parent_folder: nil)
    SkillImporter.call(library: @library, files: files, user: @user, parent_folder: parent_folder)
  end

  test "a folder holding a SKILL.md becomes a skill, and its support files are typed" do
    result = import([
      entry("web-perf/SKILL.md", skill_md("web-perf")),
      entry("web-perf/references/notes.md", "# Notes\n"),
      entry("web-perf/references/chart.png", "\x89PNG".b)
    ])

    assert result.skill?
    assert_equal "web-perf", result.folder.name
    assert_nil result.folder.parent_id
    references = result.folder.children.find_by!(name: "references")
    assert_equal "note", references.content_items.find_by!(name: "notes.md").kind
    assert_equal "attachment", references.content_items.find_by!(name: "chart.png").kind
  end

  # The folder is the name, kebab-cased, and SKILL.md is rewritten to agree:
  # a skill with two names is a skill nothing can install.
  test "the folder names the skill, and the manifest is made to say so" do
    result = import([entry("Web Perf/SKILL.md", skill_md("something-else"))])

    assert_equal "web-perf", result.folder.name
    manifest = result.folder.content_items.find_by!(name: "SKILL.md")
    assert_includes manifest.current_payload["body"], "name: web-perf"
  end

  test "a ZIP of the folder imports the same skill" do
    result = import([zip_entry("web-perf.zip",
      "web-perf/SKILL.md" => skill_md("web-perf"),
      "web-perf/references/notes.md" => "# Notes\n")])

    assert result.skill?
    assert_equal "web-perf", result.folder.name
    assert result.folder.children.find_by!(name: "references").content_items.exists?(name: "notes.md")
  end

  # Nothing wrapped these files, so the archive is the only name left.
  test "a ZIP holding the skill's files at the top is named after the archive" do
    result = import([zip_entry("Deep Research.zip", "SKILL.md" => skill_md("deep-research"))])

    assert result.skill?
    assert_equal "deep-research", result.folder.name
  end

  # Not even the archive, when the files were dropped loose: the manifest's own
  # name is the last thing to go on.
  test "files dropped loose are named by the manifest" do
    result = import([entry("SKILL.md", skill_md("tdd")), entry("refs/a.md", "# A\n")])

    assert result.skill?
    assert_equal "tdd", result.folder.name
  end

  test "a ZIP's __MACOSX noise and dotfiles are left out" do
    result = import([zip_entry("web-perf.zip",
      "web-perf/SKILL.md" => skill_md("web-perf"),
      "__MACOSX/web-perf/._SKILL.md" => "junk",
      "web-perf/.DS_Store" => "junk")])

    assert result.skill?
    assert_equal ["SKILL.md"], result.folder.content_items.active.pluck(:name)
  end

  # A ZIP entry that climbs out of the tree is refused by path, like any other
  # upload path, and the rest of the archive still lands.
  test "a ZIP entry that steps outside the tree is a row error" do
    result = import([zip_entry("web-perf.zip",
      "web-perf/SKILL.md" => skill_md("web-perf"),
      "../escape.md" => "no")])

    assert result.skill?
    assert result.files.errors.key?("../escape.md")
  end

  # The files are the person's either way; the caller is what says it is only a
  # folder.
  test "no SKILL.md lands as a folder, with FolderManager's reason for it" do
    result = import([entry("notes/a.md", "# A\n")])

    assert_not result.skill?
    assert_equal "notes", result.folder.name
    assert result.folder.content_items.exists?(name: "a.md")
    assert_match "SKILL.md", result.refusal
  end

  # Batches of fifty: every one after the first has to find the folder the first
  # one made, or a skill arrives twice under two names.
  test "importing the same skill again adds to it rather than making a second" do
    import([entry("web-perf/SKILL.md", skill_md("web-perf"))])
    result = import([entry("web-perf/references/notes.md", "# Notes\n")])

    assert_equal 1, Folder.active.where(library: @library, name: "web-perf").count
    assert result.skill?
    assert result.folder.children.find_by!(name: "references").content_items.exists?(name: "notes.md")
  end

  test "it lands in the destination folder when one is given" do
    parent = Folder.create!(library: @library, name: "inbox")
    result = import([entry("web-perf/SKILL.md", skill_md("web-perf"))], parent_folder: parent)

    assert_equal parent.id, result.folder.parent_id
    assert_equal "inbox/web-perf", result.folder.path
  end

  test "a mirror is refused: its files come from the repository" do
    mirror = Folder.create!(library: @library, name: "mirrored")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/org/skills", default_branch: "main")

    error = assert_raises(SkillImporter::ImportError) do
      import([entry("web-perf/SKILL.md", skill_md("web-perf"))], parent_folder: mirror)
    end
    assert_match "mirrors a repository", error.message
  end

  test "nothing to import says so" do
    assert_raises(SkillImporter::ImportError) { import([]) }
  end

  # A drop with no folder, no archive and no manifest has nothing to be called.
  test "files with no name to be found are refused rather than guessed at" do
    error = assert_raises(SkillImporter::ImportError) { import([entry("a.md", "# A\n")]) }
    assert_match(/folder a skill lives in/, error.message)
  end
end
