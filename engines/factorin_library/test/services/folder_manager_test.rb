# frozen_string_literal: true

require "test_helper"

# Folders and skills as every host writes them.
class FolderManagerTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Folders", owner: @user)
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, name: "open", parent: @tasks)
  end

  test "create! makes a shared row anyone in the library can see" do
    folder = FolderManager.create!(library: @library, name: "  Reading  ")

    assert_equal "Reading", folder.name, "the name is trimmed, not otherwise transformed"
    assert_equal "Reading", folder.path
    assert_nil folder.parent_id
    assert_equal @library, folder.library
  end

  test "create! nests under the parent it is given" do
    folder = FolderManager.create!(library: @library, name: "done", parent: @tasks)

    assert_equal "tasks/done", folder.path
  end

  test "create! rejects a name already taken by a sibling folder" do
    assert_raises(ActiveRecord::RecordInvalid) do
      FolderManager.create!(library: @library, name: "OPEN", parent: @tasks)
    end
  end

  test "a rename rewrites descendant folder paths and touches no content item" do
    item = create_note!(library: @library, folder: @tasks, name: "task.md", user: @user).item
    item.update_columns(updated_at: 2.days.ago)
    before = item.reload.updated_at

    FolderManager.update!(folder_id: @tasks.id, name: "chores")

    assert_equal "chores", @tasks.reload.path
    assert_equal "chores/open", @open.reload.path
    assert_equal before.to_i, item.reload.updated_at.to_i,
      "an item's path is computed from its folder, so a rename must not write to it"
  end

  test "update! with no change is a no-op" do
    assert_no_changes -> { @tasks.reload.updated_at } do
      FolderManager.update!(folder_id: @tasks.id, name: "tasks")
    end
  end

  test "move_to_folder! reparents and rewrites the subtree" do
    FolderManager.move_to_folder!(folder_id: @open.id, folder: nil)

    assert_nil @open.reload.parent_id
    assert_equal "open", @open.path
  end

  test "archive! hides the folder" do
    FolderManager.archive!(folder_id: @open.id)

    assert @open.reload.is_archived
    assert_nil Folder.active.find_by(id: @open.id), "the active scope hides archived folders"
  end

  # ── Conversion ────────────────────────────────────────────────────────────

  test "a folder with a SKILL.md and a kebab name converts to a skill" do
    folder = FolderManager.create!(library: @library, name: "my-skill")
    NoteManager.create!(library: @library, user: @user, folder: folder, name: "SKILL.md",
      body: "---\nname: my-skill\ndescription: Does a thing\n---\n\nBody")

    assert FolderManager.convertible_to_skill?(folder)
    FolderManager.convert_to_skill!(folder_id: folder.id)

    assert folder.reload.skill?
    assert SkillIndex.find_by(folder_id: folder.id), "converting builds the skill's index row"
  end

  # A file inside a skill belongs to the skill (ContentIndexerBase.skip?), so
  # converting has to move every file already there across that seam, in both
  # directions: the SKILL.md a folder had before it became a skill is not a
  # library note afterward, and is one again once the skill is a folder.
  test "converting moves the folder's files out of their kind indexes, and back" do
    folder = FolderManager.create!(library: @library, name: "my-skill")
    manifest = NoteManager.create!(library: @library, user: @user, folder: folder, name: "SKILL.md",
      body: "---\nname: my-skill\ndescription: Does a thing\n---\n\nBody")
    sub = FolderManager.create!(library: @library, name: "scripts", parent: folder)
    helper = PromptManager.create!(library: @library, user: @user, folder: sub, name: "helper.md", body: "x")
    assert NoteIndex.exists?(content_item_id: manifest.id)
    assert PromptIndex.exists?(content_item_id: helper.id)

    FolderManager.convert_to_skill!(folder_id: folder.id)

    refute NoteIndex.exists?(content_item_id: manifest.id), "the manifest is the skill's, not a library note"
    refute PromptIndex.exists?(content_item_id: helper.id), "a file in a subfolder is the skill's too"

    FolderManager.convert_to_folder!(folder_id: folder.id)

    assert NoteIndex.exists?(content_item_id: manifest.id), "a plain folder's SKILL.md is a note again"
    assert PromptIndex.exists?(content_item_id: helper.id)
  end

  test "a folder without a SKILL.md cannot become a skill" do
    folder = FolderManager.create!(library: @library, name: "my-skill")

    refute FolderManager.convertible_to_skill?(folder)
    error = assert_raises(FolderManager::NotConvertibleError) do
      FolderManager.convert_to_skill!(folder_id: folder.id)
    end
    assert_match "SKILL.md", error.message
    assert_nil folder.reload.kind
  end

  # The spec wants a lowercase hyphenated folder, so the library applies that
  # rather than refusing and leaving somebody holding a rule it could have
  # followed.
  test "a folder whose name is not kebab-case is renamed, not refused" do
    folder = FolderManager.create!(library: @library, name: "My Cool Skill")
    NoteManager.create!(library: @library, user: @user, folder: folder, name: "SKILL.md",
      body: "---\n---\n")

    assert FolderManager.convertible_to_skill?(folder)
    FolderManager.convert_to_skill!(folder_id: folder.id)

    assert_equal "my-cool-skill", folder.reload.name
    assert folder.skill?
  end

  # The manifest's `name` is the skill's identity and every installer expects it
  # to match the folder, so kebab-casing the folder carries it across. The name
  # the person typed is not kept anywhere: a skill has one name.
  test "kebab-casing the folder carries the new name into the manifest" do
    folder = FolderManager.create!(library: @library, name: "My Cool Skill")
    NoteManager.create!(library: @library, user: @user, folder: folder, name: "SKILL.md",
      body: "---\n---\n")

    FolderManager.convert_to_skill!(folder_id: folder.id)

    skill = Skill.facade_from(folder.reload)
    assert_equal "my-cool-skill", skill.frontmatter["name"]
    assert_equal "my-cool-skill", skill.label
    refute_includes skill.skill_md_content, "label:"
    manifest = folder.content_items.find_by!(name: "SKILL.md").current_version
    assert_equal "system", manifest.source
    assert_equal "Named my-cool-skill as it became a skill", manifest.message
  end

  # A conversion waits its turn among the library's moves, and the move it
  # waited for may take the folder out of the grant it was asked under: the
  # move lands here as the converter's LinkRewriter.serialize! returns.
  test "a conversion is asked of the folder as the move it waited for left it" do
    editor = create_user!("editor")
    shared = create_folder!(library: @library, name: "Shared")
    private_folder = create_folder!(library: @library, name: "Private")
    folder = create_folder!(library: @library, name: "My Skill", parent: shared)
    manifest = NoteManager.create!(library: @library, user: @user, folder: folder, name: "SKILL.md", body: "---\n---\n")
    grant!(editor, shared, role: "editor")

    serialize = LinkRewriter.method(:serialize!)
    moved = false
    move_while_waiting = lambda do |library_id|
      serialize.call(library_id)
      next if moved

      moved = true
      FolderManager.move_to_folder!(folder_id: folder.id, folder: private_folder)
    end

    assert_raises(RoleGuard::Refused) do
      LinkRewriter.stub(:serialize!, move_while_waiting) do
        FolderManager.convert_to_skill!(folder_id: folder.id, user: editor)
      end
    end
    assert moved, "the move landed while the conversion waited"
    folder.reload
    assert_nil folder.kind
    assert_equal "My Skill", folder.name
    assert_equal 1, ContentItem.find(manifest.id).content_versions.count, "the manifest was not renamed into"
  end

  # An already-kebab name is left exactly as it is.
  test "a folder already named correctly is not relabeled" do
    folder = FolderManager.create!(library: @library, name: "already-fine")
    NoteManager.create!(library: @library, user: @user, folder: folder, name: "SKILL.md",
      body: "---\n---\n")

    FolderManager.convert_to_skill!(folder_id: folder.id)

    assert_equal "already-fine", folder.reload.name
  end

  test "a folder with no SKILL.md still cannot become a skill" do
    folder = FolderManager.create!(library: @library, name: "empty-folder")

    refute FolderManager.convertible_to_skill?(folder)
    assert_raises(FolderManager::NotConvertibleError) do
      FolderManager.convert_to_skill!(folder_id: folder.id)
    end
  end

  test "converting a skill back to a folder drops its skill identity but keeps its files" do
    skill_folder = create_skill!(library: @library, name: "data-analysis", user: @user)
    declaration = RequirementsDeclaration.build(integrations: [], skills: ["data-analysis/SKILL.md"])
    PromptManager.create!(library: @library, name: "Analyze.md", user: @user, body: "Do the thing.",
      user_frontmatter: {"metadata" => {RequirementsDeclaration::KEY => declaration}})
    file_count = skill_folder.content_items.count
    assert file_count.positive?
    assert SkillIndex.find_by(folder_id: skill_folder.id)
    assert_equal 1, skill_folder.dependent_requirements.count

    FolderManager.convert_to_folder!(folder_id: skill_folder.id)

    refute skill_folder.reload.skill?
    assert_nil skill_folder.kind
    assert_equal file_count, skill_folder.content_items.count
    assert_nil SkillIndex.find_by(folder_id: skill_folder.id)
    assert_equal 0, skill_folder.content_requirements.count
    assert_equal 0, skill_folder.dependent_requirements.count
  end

  test "converting is idempotent in both directions" do
    skill_folder = create_skill!(library: @library, name: "github-search", user: @user)

    assert_equal skill_folder, FolderManager.convert_to_skill!(folder_id: skill_folder.id)

    assert_equal @tasks, FolderManager.convert_to_folder!(folder_id: @tasks.id)
  end

  # ─ Skill boundary ─────────────────────────────────────────────────────────
  #
  # A skill is a Folder and its support files live in real subfolders. None of
  # those subfolders may be reparented into the ordinary library, which would
  # take the files with it and leave a skill that no longer holds what its
  # SKILL.md refers to. The skill would keep working right up until something
  # read the missing file.

  test "a folder inside a skill cannot be moved out of it" do
    skill, inside = skill_with_scripts

    assert_equal skill, inside.enclosing_skill

    assert_raises(FolderManager::SkillBoundaryError) do
      FolderManager.update!(folder_id: inside.id, parent: nil)
    end
    assert_equal skill, inside.reload.enclosing_skill
  end

  test "a folder inside a skill cannot be moved into a different skill" do
    _skill, inside = skill_with_scripts
    other_skill = create_skill!(library: @library, name: "github-search", user: @user)

    assert_raises(FolderManager::SkillBoundaryError) do
      FolderManager.update!(folder_id: inside.id, parent: other_skill)
    end
  end

  # The converse: an ordinary folder must not be moved INTO a skill either, or
  # library content ends up inside a skill's subtree where the tree builder
  # renders it as a skill file.
  test "an ordinary folder cannot be moved into a skill" do
    skill, _inside = skill_with_scripts

    assert_raises(FolderManager::SkillBoundaryError) do
      FolderManager.update!(folder_id: @tasks.id, parent: skill)
    end
  end

  test "moving within the same skill is still allowed" do
    skill, inside = skill_with_scripts
    sibling = create_folder!(library: @library, parent: skill, name: "references-2")

    FolderManager.update!(folder_id: inside.id, parent: sibling)

    assert_equal sibling, inside.reload.parent
    assert_equal skill, inside.enclosing_skill
  end

  test "the skill itself can still be moved" do
    skill, _inside = skill_with_scripts

    FolderManager.update!(folder_id: skill.id, parent: @tasks)

    assert_equal @tasks, skill.reload.parent
  end

  test "renaming inside a skill is untouched" do
    _skill, inside = skill_with_scripts

    FolderManager.update!(folder_id: inside.id, name: "tools")

    assert_equal "tools", inside.reload.name
  end

  private

  # A skill with a support folder in it. Answers both.
  def skill_with_scripts
    skill = create_skill!(library: @library, name: "data-analysis", user: @user)
    [skill, create_folder!(library: @library, parent: skill, name: "scripts")]
  end
end
