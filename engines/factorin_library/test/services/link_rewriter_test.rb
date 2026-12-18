# frozen_string_literal: true

require "test_helper"

# Moving or renaming a file, a folder or a skill rewrites the links to it in
# every body that names it, as a new version by the mover; a file the mover
# cannot write is left as written, and the move still lands.
class LinkRewriterTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Rewriting", owner: @user)
    @notes = create_folder!(library: @library, name: "Notes")
    @archive = create_folder!(library: @library, name: "Archive")
    @plan = note("Plan.md", "The plan.", folder: @notes)
  end

  def note(name, body, folder: nil) = create_note!(library: @library, folder: folder, name: name, body: body, user: @user).content_item

  def body(item) = item.reload.current_payload["body"].chomp

  test "moving a file rewrites a root path and a relative one, and leaves a bare name that still resolves" do
    index = note("Index.md", "[plan](Notes/Plan.md), [rel](./Notes/Plan.md#top) and [[Plan]]")

    NoteManager.move_to_folder!(item_id: @plan.id, folder: @archive, user: @user)

    assert_equal "[plan](Archive/Plan.md), [rel](./Archive/Plan.md#top) and [[Plan]]", body(index)
    assert_equal [@plan.id], index.outgoing_links.reload.pluck(:target_item_id).uniq
  end

  test "the rewrite is a new version written by the person who moved the file" do
    mover = create_user!("mover")
    add_member!(@library, mover, role: "editor")
    index = note("Index.md", "[plan](Notes/Plan.md)")
    versions = index.content_versions.count

    NoteManager.move_to_folder!(item_id: @plan.id, folder: @archive, user: mover)

    assert_equal versions + 1, index.content_versions.reload.count
    assert_equal mover, index.reload.current_version.user
  end

  test "renaming a file rewrites a bare name, and keeps a .md left off left off" do
    index = note("Index.md", "[[Plan]], [[Plan.md]] and [plan](Notes/Plan.md)")

    NoteManager.update!(item_id: @plan.id, name: "Roadmap", user: @user)

    assert_equal "[[Roadmap]], [[Roadmap.md]] and [plan](Notes/Roadmap.md)", body(index)
  end

  test "a markdown link by name to a file beside it is a relative path, rewritten when a move parts them" do
    test = note("Test.md", "x")
    root = note("Root.md", "[Test](Test.md), [bare](Test) and [[Test]]")

    NoteManager.move_to_folder!(item_id: test.id, folder: @notes, user: @user)
    assert_equal "[Test](Notes/Test.md), [bare](Notes/Test.md) and [[Test]]", body(root)

    NoteManager.move_to_folder!(item_id: test.id, folder: nil, user: @user)
    assert_equal "[Test](Test.md), [bare](Test.md) and [[Test]]", body(root)
  end

  test "below the root a markdown link is rewritten from its file's folder, keeping a ./ only where it was written" do
    sub = create_folder!(library: @library, name: "Sub", parent: @notes)
    index = note("Index.md", "[plan](Plan.md) and [dot](./Plan.md)", folder: @notes)

    NoteManager.move_to_folder!(item_id: @plan.id, folder: sub, user: @user)
    assert_equal "[plan](Sub/Plan.md) and [dot](./Sub/Plan.md)", body(index)
  end

  test "a markdown path from the root with no /, as Obsidian writes one, is left alone while it reaches, and rewritten with a / once it does not" do
    elsewhere = create_folder!(library: @library, name: "Elsewhere")
    index = note("Index.md", "[plan](Notes/Plan.md)", folder: elsewhere)
    NoteManager.move_to_folder!(item_id: index.id, folder: @archive, user: @user)
    assert_equal "[plan](Notes/Plan.md)", body(index)

    NoteManager.move_to_folder!(item_id: @plan.id, folder: elsewhere, user: @user)
    assert_equal "[plan](/Elsewhere/Plan.md)", body(index)
  end

  test "a moved file's markdown link by name to a file it left behind becomes ../" do
    index = note("Index.md", "[plan](Plan.md)", folder: @notes)

    NoteManager.move_to_folder!(item_id: index.id, folder: @archive, user: @user)
    assert_equal "[plan](../Notes/Plan.md)", body(index)
  end

  test "a markdown link by name to a file in another folder is a name, as Obsidian's shortest path writes it, and is left alone" do
    index = note("Index.md", "[plan](Plan.md)")

    NoteManager.move_to_folder!(item_id: @plan.id, folder: @archive, user: @user)
    assert_equal "[plan](Plan.md)", body(index)
  end

  test "files moved together in a folder keep their markdown links by name" do
    index = note("Index.md", "[plan](Plan.md)", folder: @notes)

    FolderManager.update!(folder_id: @notes.id, parent: @archive, user: @user)
    assert_equal "[plan](Plan.md)", body(index)
  end

  test "the version message says whether the file was moved or renamed, and names no path" do
    index = note("Index.md", "[plan](Notes/Plan.md)")

    NoteManager.move_to_folder!(item_id: @plan.id, folder: @archive, user: @user)
    assert_equal "Updated links after a move", index.reload.current_version.message

    NoteManager.update!(item_id: @plan.id, name: "Roadmap.md", user: @user)
    assert_equal "Updated links after a rename", index.reload.current_version.message

    FolderManager.update!(folder_id: @archive.id, name: "Old", user: @user)
    assert_equal "Updated links after a rename", index.reload.current_version.message
  end

  test "renaming a folder rewrites the links to everything under it" do
    index = note("Index.md", "[plan](Notes/Plan.md) and [[Notes/Plan.md|the plan]]")

    FolderManager.update!(folder_id: @notes.id, name: "Docs", user: @user)

    assert_equal "[plan](Docs/Plan.md) and [[Docs/Plan.md|the plan]]", body(index)
  end

  test "an encoded link stays encoded" do
    spaced = note("Big Plan.md", "x", folder: @notes)
    index = note("Index.md", "[big](Notes/Big%20Plan.md)")

    NoteManager.move_to_folder!(item_id: spaced.id, folder: @archive, user: @user)

    assert_equal "[big](Archive/Big%20Plan.md)", body(index)
  end

  test "a moved file's own relative links are recomputed from where it lands" do
    research = create_folder!(library: @library, name: "Research")
    note("Basic.md", "x", folder: research)
    moved = note("Summary.md", "[basic](../Research/Basic.md)", folder: @notes)

    NoteManager.move_to_folder!(item_id: moved.id, folder: nil, user: @user)

    assert_equal "[basic](./Research/Basic.md)", body(moved)
  end

  test "moving a skill rewrites a link to its SKILL.md" do
    skill = create_skill!(library: @library, name: "tidy-mail", user: @user)
    index = note("Index.md", "Follow [[tidy-mail/SKILL.md]]")

    SkillManager.move_to_folder!(skill_id: skill.id, folder: @archive, user: @user)

    assert_equal "Follow [[Archive/tidy-mail/SKILL.md]]", body(index)
  end

  test "a file the mover cannot write is left as written and shows broken, and the move lands" do
    mover = create_user!("custom")
    grant!(mover, @notes, role: "editor")
    sub = create_folder!(library: @library, name: "Sub", parent: @notes)
    index = note("Index.md", "[plan](Notes/Plan.md)")

    NoteManager.move_to_folder!(item_id: @plan.id, folder: sub, user: mover)

    assert_equal sub.id, @plan.reload.folder_id
    assert_equal "[plan](Notes/Plan.md)", body(index)
    assert_predicate index.outgoing_links.reload.first, :broken?
  end

  test "a custom member moves a skill a prompt outside their grants requires: the move lands and the prompt's reference is unresolved" do
    mover = create_user!("custom")
    grant!(mover, @notes, role: "editor")
    skill = create_skill!(library: @library, name: "tidy-mail", parent: @notes, user: @user)
    sub = create_folder!(library: @library, name: "Sub", parent: @notes)
    prompt = create_requiring_prompt!(library: @library, name: "Triage.md", user: @user, skills: ["Notes/tidy-mail/SKILL.md"]).item

    SkillManager.move_to_folder!(skill_id: skill.id, folder: sub, user: mover)

    assert_equal sub.id, skill.reload.parent_id
    assert_equal ["Notes/tidy-mail/SKILL.md"], prompt.reload.content_requirements.pluck(:reference)
    assert_equal [nil], prompt.content_requirements.pluck(:requirement_id)
  end

  test "archiving the target after a move marks the rewritten link broken" do
    index = note("Index.md", "[plan](Notes/Plan.md)")
    NoteManager.move_to_folder!(item_id: @plan.id, folder: @archive, user: @user)

    NoteManager.archive!(item_id: @plan.id, user: @user)

    assert_predicate index.outgoing_links.reload.first, :broken?
  end

  test "the rewrite is a version of its own, so a writer holding the version before it is refused" do
    index = note("Index.md", "[plan](Notes/Plan.md)")
    NoteManager.update!(item_id: index.id, body: "[plan](Notes/Plan.md) again", user: @user, source: "drive")
    read = index.reload.current_version.version_number

    NoteManager.update!(item_id: @plan.id, name: "Roadmap", user: @user, source: "drive")

    assert_equal read + 1, index.reload.current_version.version_number
    assert_equal "[plan](Notes/Roadmap.md) again", body(index)
    assert_raises(VersionGuard::Stale) do
      NoteManager.update!(item_id: index.id, body: "stale", base_version: read, user: @user, source: "drive")
    end
  end

  test "a renamed file's link to itself is rewritten in a version of its own" do
    NoteManager.update!(item_id: @plan.id, body: "[top](Plan.md#top)", user: @user, source: "drive")
    read = @plan.reload.current_version.version_number

    NoteManager.update!(item_id: @plan.id, name: "Roadmap", user: @user, source: "drive")

    assert_equal "[top](Roadmap.md#top)", body(@plan)
    assert_equal read + 1, @plan.current_version.version_number
    assert_raises(VersionGuard::Stale) do
      NoteManager.update!(item_id: @plan.id, body: "stale", base_version: read, user: @user, source: "drive")
    end
  end

  test "a folder renamed as it becomes a skill keeps the links into it" do
    folder = create_folder!(library: @library, name: "My Skill")
    NoteManager.create!(library: @library, user: @user, folder: folder, name: "SKILL.md",
      body: "---\nname: My Skill\ndescription: Does a thing\n---\n\nBody")
    guide = note("Guide.md", "x", folder: folder)
    index = note("Index.md", "[guide](My%20Skill/Guide.md)")
    install = note("Install.md", "[install](My%20Skill/SKILL.md)")

    FolderManager.convert_to_skill!(folder_id: folder.id, user: @user)

    assert_equal "my-skill", folder.reload.name
    assert_equal "[guide](my-skill/Guide.md)", body(index)
    assert_equal [guide.id], index.outgoing_links.reload.pluck(:target_item_id)
    assert_equal "[install](my-skill/SKILL.md)", body(install)
    assert_equal [folder.id], install.outgoing_links.reload.pluck(:target_folder_id)
  end

  test "a bare name a rename makes ambiguous becomes the path" do
    other = create_folder!(library: @library, name: "Other")
    note("Roadmap.md", "x", folder: other)
    index = note("Index.md", "[[Plan]]", folder: @archive)

    NoteManager.update!(item_id: @plan.id, name: "Roadmap", user: @user)

    assert_equal "[[/Notes/Roadmap.md]]", body(index)
    assert_equal [@plan.id], index.outgoing_links.reload.pluck(:target_item_id)
  end

  test "a name with a character a link reads is escaped in it" do
    index = note("Index.md", "[[Plan]] and [plan](Notes/Plan.md)")

    NoteManager.update!(item_id: @plan.id, name: "Plan#2", user: @user)

    assert_equal "[[Plan%232]] and [plan](Notes/Plan%232.md)", body(index)
    assert_equal [@plan.id], index.outgoing_links.reload.pluck(:target_item_id).uniq
  end

  test "a plus in a new name is escaped, as the resolver reads one as a space" do
    index = note("Index.md", "[[Plan]] and [plan](Notes/Plan.md)")

    NoteManager.update!(item_id: @plan.id, name: "C++", user: @user)

    assert_equal "[[C%2B%2B]] and [plan](Notes/C%2B%2B.md)", body(index)
    assert_equal [@plan.id], index.outgoing_links.reload.pluck(:target_item_id).uniq
  end

  test "renaming a file in a skill's editor rewrites a link to it" do
    skill = SkillManager.create!(library: @library, name: "tidy", description: "Tidies", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "a.md", body: "x", user: @user)
    index = note("Index.md", "[a](tidy/references/a.md)")

    SkillFileManager.update_file!(skill_id: skill.id, original_path: "references/a.md",
      directory: "references/", filename: "b.md", user: @user)

    assert_equal "[a](tidy/references/b.md)", body(index)
  end

  test "a file under a read-only mirror is left as written, and the move lands" do
    configured = FactorinLibrary.config.mirror_writer
    FactorinLibrary.config.mirror_writer = nil
    mirror = create_folder!(library: @library, name: "mirror")
    index = NoteManager.create!(library: @library, folder: mirror, name: "Index.md", body: "[plan](Notes/Plan.md)",
      user: @user, source: "git", from_git_sync: true).item
    mirror.create_git_source!(source: "github", source_url: "https://github.com/org/mirror", default_branch: "main")
    versions = index.content_versions.count

    NoteManager.move_to_folder!(item_id: @plan.id, folder: @archive, user: @user)

    assert_equal @archive.id, @plan.reload.folder_id
    assert_equal "[plan](Notes/Plan.md)", body(index)
    assert_equal versions, index.content_versions.reload.count
    assert_predicate index.outgoing_links.reload.first, :broken?
  ensure
    FactorinLibrary.config.mirror_writer = configured
  end

  class RecordingWriter
    attr_reader :writes

    def initialize = @writes = []

    def writes?(_mirror) = true

    def write(mirror, **)
      result = ActiveRecord::Base.transaction(requires_new: true) { yield }
      @writes << mirror
      result
    end
  end

  test "a file under a mirror written back is rewritten only as part of a write to that mirror" do
    configured = FactorinLibrary.config.mirror_writer
    writer = FactorinLibrary.config.mirror_writer = RecordingWriter.new
    mirror = create_folder!(library: @library, name: "mirror")
    docs = create_folder!(library: @library, name: "docs", parent: mirror)
    inside = NoteManager.create!(library: @library, folder: mirror, name: "Guide.md", body: "g",
      user: @user, source: "git", from_git_sync: true).item
    index = NoteManager.create!(library: @library, folder: mirror, name: "Index.md",
      body: "[plan](/Notes/Plan.md) and [guide](/mirror/Guide.md)", user: @user, source: "git", from_git_sync: true).item
    mirror.create_git_source!(source: "github", source_url: "https://github.com/org/mirror", default_branch: "main")

    NoteManager.move_to_folder!(item_id: @plan.id, folder: @archive, user: @user)

    assert_empty writer.writes, "a move outside the mirror writes nothing to its repository"
    assert_equal "[plan](/Notes/Plan.md) and [guide](/mirror/Guide.md)", body(index)

    NoteManager.move_to_folder!(item_id: inside.id, folder: docs, user: @user)

    assert_equal [mirror], writer.writes, "the rewrite joined the move's own write"
    assert_equal "[plan](/Notes/Plan.md) and [guide](/mirror/docs/Guide.md)", body(index)
  ensure
    FactorinLibrary.config.mirror_writer = configured
  end
end
