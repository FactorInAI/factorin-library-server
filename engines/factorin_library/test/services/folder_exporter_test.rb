require "test_helper"
require "zip"

class FolderExporterTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Folder exports", owner: @user)
  end

  test "folder downloads preserve nested files, frontmatter, binary bytes and empty folders" do
    folder = create_folder!(library: @library, name: "tasks")
    open_folder = create_folder!(library: @library, parent: folder, name: "open")
    empty = create_folder!(library: @library, parent: folder, name: "empty")
    create_folder!(library: @library, parent: folder, name: "also empty")
    create_note!(library: @library, folder: open_folder, name: "Task.md", body: "Body", user: @user,
      user_frontmatter: {"topic" => "testing"})
    create_attachment!(library: @library, folder: empty, name: "image.png", user: @user)
    create_note!(library: @library, name: "Elsewhere.md", user: @user)

    files = unzip(FolderExporter.new(folder: folder).call)

    assert_equal sample_png.b, files["tasks/empty/image.png"].b
    assert_includes files["tasks/open/Task.md"], "topic: testing"
    assert_includes files["tasks/open/Task.md"], "Body"
    assert files.key?("tasks/also empty/")
    assert_equal ["tasks/"], files.keys.map { it[%r{\A[^/]+/}] }.uniq, "nothing outside the folder is in its archive"
  end

  test "an archived file and an archived folder stay out of the archive" do
    folder = create_folder!(library: @library, name: "tasks")
    create_note!(library: @library, folder: folder, name: "Kept.md", user: @user)
    gone = create_note!(library: @library, folder: folder, name: "Gone.md", user: @user)
    NoteManager.archive!(item_id: gone.id, user: @user)
    old = create_folder!(library: @library, parent: folder, name: "old")
    FolderManager.archive!(folder_id: old.id, user: @user)

    assert_equal ["tasks/", "tasks/Kept.md"], unzip(FolderExporter.new(folder: folder).call).keys.sort
  end

  test "skill and folder exports produce the same current tree" do
    skill = create_skill!(library: @library, name: "data-analysis", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "scripts/", filename: "analyze.py", body: "print('hi')\n", user: @user)

    assert_equal unzip(FolderExporter.new(folder: skill).call),
      unzip(SkillExporter.new(skill: Skill.facade_from(skill), user: @user).call)
  end

  private

  def unzip(bytes)
    result = {}
    Zip::File.open_buffer(bytes) do |zip|
      zip.each { |entry| result[entry.name] = entry.directory? ? "" : entry.get_input_stream.read }
    end
    result
  end
end
