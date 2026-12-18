require "test_helper"

# The files inside a skill. SkillManager owns the skill and its manifest;
# everything a person adds beneath it goes through SkillFileManager.
class SkillFileManagerTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Skill files", owner: @user)
    @member = create_user!("member")
  end

  # ---- File operations ----

  # ── Renaming is not writing ───────────────────────────────────────────────
  #
  # A support file whose bytes are not text has no editor, so the form only
  # ever renames or moves it, and passing no body says so at no cost. Reading
  # the file back out of object storage and handing it in as new content would
  # download it, upload it again at a fresh key and mint a version identical
  # to the one before it.

  test "renaming a binary support file touches neither its bytes nor its history" do
    skill = SkillManager.create!(library: @library, name: "Renamer",
      description: "Renames", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "assets/",
      filename: "diagram.png", body: sample_png, user: @user)

    item = SkillFileManager.find_file(skill_id: skill.id, path: "assets/diagram.png")
    key = Attachment.facade_from(item).storage_key

    assert_no_difference -> { item.content_versions.count } do
      SkillFileManager.update_file!(skill_id: skill.id, original_path: "assets/diagram.png",
        directory: "assets/", filename: "chart.png", user: @user)
    end

    renamed = Attachment.facade_from(ContentItem.find(item.id))
    assert_equal "chart.png", renamed.name
    assert_equal key, renamed.storage_key, "a rename must not mint a new storage key"
    assert_equal sample_png, renamed.body
    assert_equal "#{skill.path}/assets/chart.png", renamed.item.path
    # A skill's file is the skill's: it has no row in the attachments index to
    # go stale (ContentIndexerBase.skip?).
    assert_nil AttachmentIndex.find_by(content_item_id: item.id)
  end

  test "renaming a text support file writes no version either" do
    skill = SkillManager.create!(library: @library, name: "Renamer Two",
      description: "Renames", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/",
      filename: "notes.md", body: "# Notes\n", user: @user)

    item = SkillFileManager.find_file(skill_id: skill.id, path: "references/notes.md")

    assert_no_difference -> { item.content_versions.count } do
      SkillFileManager.update_file!(skill_id: skill.id, original_path: "references/notes.md",
        directory: "references/", filename: "renamed.md", user: @user)
    end

    assert_equal "renamed.md", ContentItem.find(item.id).name
    assert_equal "# Notes\n", Note.facade_from(ContentItem.find(item.id)).body
  end

  # ── The skill root is a place ─────────────────────────────────────────────
  #
  # A blank directory means the skill's own root. Refusing it would make every
  # file there uneditable and uncreatable — SKILL.md, and the README.md a
  # GitHub import drops beside it — while the directory picker offers "(root)"
  # as a choice.

  def skill_with_root_file(name: "README.md", body: "# Read me\n")
    skill = SkillManager.create!(library: @library, name: "Rooted",
      description: "Has root files", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "", filename: name,
      body: body, user: @user)
    Skill.load(skill.id)
  end

  test "a file can be created at the skill root" do
    skill = skill_with_root_file

    assert_equal "# Read me\n", skill.files["README.md"]
  end

  test "a file at the skill root can be edited" do
    skill = skill_with_root_file

    SkillFileManager.update_file!(skill_id: skill.id, original_path: "README.md",
      directory: "", filename: "README.md", body: "# Edited\n", user: @user)

    assert_equal "# Edited\n", Skill.load(skill.id).files["README.md"]
  end

  # ── The manifest is a file, and stays canonical ───────────────────────────

  test "editing SKILL.md forces its name back to the folder's" do
    skill = SkillManager.create!(library: @library, name: "Canonical",
      description: "Original", user: @user)

    SkillFileManager.update_file!(skill_id: skill.id, original_path: "SKILL.md",
      directory: "", filename: "SKILL.md", user: @user,
      body: "---\nname: something-else\ndescription: Typed in\n---\n\n# Prose\n")

    reloaded = Skill.load(skill.id)
    assert_equal "canonical", reloaded.frontmatter["name"], "the folder names the skill"
    assert_equal "Typed in", reloaded.description
    assert_equal "Typed in", SkillIndex.find_by(folder_id: skill.id).description,
      "a description typed into the file has to reach the catalog"
  end

  # ── An inherited license is not the manifest's to claim ───────────────────
  #
  # Skill#license falls back to the folder chain, so carrying it forward on an
  # unrelated edit would write an inherited license into the file as if it had
  # been set there — and inheritance would stop being inheritance.

  test "an unrelated edit does not freeze an inherited license into SKILL.md" do
    parent = Folder.create!(library: @library, name: "licensed", license: "MIT")
    skill = SkillManager.create!(library: @library, name: "Inheritor",
      description: "Original", folder: parent, user: @user)

    assert_equal "MIT", Skill.load(skill.id).license, "it inherits before the edit"

    SkillManager.update!(skill_id: skill.id, user: @user, description: "Changed")

    reloaded = Skill.load(skill.id)
    refute_includes reloaded.skill_md_content, "license:",
      "the manifest must not claim a license nobody set on it"
    assert_equal "MIT", reloaded.license, "and it still inherits after"
  end

  test "a description can be cleared, not only replaced" do
    skill = SkillManager.create!(library: @library, name: "Clearable",
      description: "Original", user: @user)

    SkillManager.update!(skill_id: skill.id, user: @user, description: "")

    assert_equal "", Skill.load(skill.id).description.to_s
  end

  # add_file! tests
  test "add_file! adds a file to an existing directory" do
    skill = SkillManager.create!(
      library: @library,
      name: "File Test Skill",
      description: "Testing file ops",
      user: @user
    )

    updated_skill = SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "example.yml",
      body: "key: value",
      user: @user
    )

    assert_equal "key: value", updated_skill.references["example.yml"]
  end

  test "add_file! creates directory if it doesn't exist" do
    skill = SkillManager.create!(
      library: @library,
      name: "Dir Test Skill",
      description: "Testing dir creation",
      user: @user
    )

    updated_skill = SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "scripts/",
      filename: "setup.sh",
      body: "#!/bin/bash\necho hello",
      user: @user
    )

    assert_equal "#!/bin/bash\necho hello", updated_skill.scripts["setup.sh"]
  end

  test "add_file! preserves existing tree files" do
    skill = SkillManager.create!(
      library: @library,
      name: "Preserve Test",
      description: "Testing preservation",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "first.yml",
      body: "first: true",
      user: @user
    )

    updated_skill = SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "second.yml",
      body: "second: true",
      user: @user
    )

    # Both files should exist
    assert_equal "first: true", updated_skill.references["first.yml"]
    assert_equal "second: true", updated_skill.references["second.yml"]
    # SKILL.md should still be there
    assert_not_nil updated_skill.tree["SKILL.md"]
  end

  test "add_file! rejects duplicate filenames" do
    skill = SkillManager.create!(
      library: @library,
      name: "Dup Test",
      description: "Testing duplicates",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "example.yml",
      body: "key: value",
      user: @user
    )

    error = assert_raises(ArgumentError) do
      SkillFileManager.add_file!(
        skill_id: skill.id,
        directory: "references/",
        filename: "example.yml",
        body: "other: value",
        user: @user
      )
    end

    assert_match(/already exists/, error.message)
  end

  test "add_file! validates filename format" do
    skill = SkillManager.create!(
      library: @library,
      name: "Validate Name",
      description: "Testing name validation",
      user: @user
    )

    error = assert_raises(ArgumentError) do
      SkillFileManager.add_file!(
        skill_id: skill.id,
        directory: "references/",
        filename: "bad file name.yml",
        body: "content",
        user: @user
      )
    end

    assert_match(/Invalid filename/, error.message)
  end

  test "add_file! allows uppercase filenames" do
    skill = SkillManager.create!(
      library: @library,
      name: "Upper Test",
      description: "Testing upper",
      user: @user
    )

    updated_skill = SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "README.md",
      body: "content",
      user: @user
    )

    assert_equal "content\n", updated_skill.references["README.md"]
  end

  test "add_file! rejects filenames without extension" do
    skill = SkillManager.create!(
      library: @library,
      name: "Ext Test",
      description: "Testing extension",
      user: @user
    )

    error = assert_raises(ArgumentError) do
      SkillFileManager.add_file!(
        skill_id: skill.id,
        directory: "references/",
        filename: "noextension",
        body: "content",
        user: @user
      )
    end

    assert_match(/Invalid filename/, error.message)
  end

  test "add_file! creates a ContentVersion for the new file" do
    skill = SkillManager.create!(
      library: @library,
      name: "Version File",
      description: "Testing versions",
      user: @user
    )

    updated_skill = SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "example.yml",
      body: "key: value",
      user: @user
    )

    item = updated_skill.folder.children.find_by(name: "references").content_items.find_by(name: "example.yml")
    assert_equal 1, item.content_versions.count
  end

  # update_file! tests
  test "update_file! updates file content" do
    skill = SkillManager.create!(
      library: @library,
      name: "Update Content",
      description: "Testing content update",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "example.yml",
      body: "key: old",
      user: @user
    )

    updated_skill = SkillFileManager.update_file!(
      skill_id: skill.id,
      original_path: "references/example.yml",
      directory: "references/",
      filename: "example.yml",
      body: "key: new",
      user: @user
    )

    assert_equal "key: new", updated_skill.references["example.yml"]
  end

  test "update_file! renames a file" do
    skill = SkillManager.create!(
      library: @library,
      name: "Rename Test",
      description: "Testing rename",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "old-name.yml",
      body: "content",
      user: @user
    )

    updated_skill = SkillFileManager.update_file!(
      skill_id: skill.id,
      original_path: "references/old-name.yml",
      directory: "references/",
      filename: "new-name.yml",
      body: "content",
      user: @user
    )

    assert_nil updated_skill.references["old-name.yml"]
    assert_equal "content", updated_skill.references["new-name.yml"]
  end

  test "update_file! moves a file to a different directory" do
    skill = SkillManager.create!(
      library: @library,
      name: "Move Test",
      description: "Testing move",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "example.yml",
      body: "content",
      user: @user
    )

    updated_skill = SkillFileManager.update_file!(
      skill_id: skill.id,
      original_path: "references/example.yml",
      directory: "scripts/",
      filename: "example.yml",
      body: "content",
      user: @user
    )

    # references/ should be cleaned up since empty
    assert_nil updated_skill.tree["references/"]
    assert_equal "content", updated_skill.scripts["example.yml"]
  end

  test "update_file! raises for nonexistent file" do
    skill = SkillManager.create!(
      library: @library,
      name: "NotFound Test",
      description: "Testing not found",
      user: @user
    )

    error = assert_raises(ArgumentError) do
      SkillFileManager.update_file!(
        skill_id: skill.id,
        original_path: "references/nonexistent.yml",
        directory: "references/",
        filename: "nonexistent.yml",
        body: "content",
        user: @user
      )
    end

    assert_match(/not found/, error.message)
  end

  # delete_file! tests
  test "delete_file! removes a file" do
    skill = SkillManager.create!(
      library: @library,
      name: "Delete Test",
      description: "Testing delete",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "example.yml",
      body: "content",
      user: @user
    )

    updated_skill = SkillFileManager.delete_file!(
      skill_id: skill.id,
      file_path: "references/example.yml",
      user: @user
    )

    assert_nil updated_skill.tree["references/"]
    assert_not_nil updated_skill.tree["SKILL.md"]
  end

  test "delete_file! preserves other files in same directory" do
    skill = SkillManager.create!(
      library: @library,
      name: "Preserve Delete",
      description: "Testing preserve on delete",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "keep.yml",
      body: "keep",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "delete-me.yml",
      body: "delete",
      user: @user
    )

    updated_skill = SkillFileManager.delete_file!(
      skill_id: skill.id,
      file_path: "references/delete-me.yml",
      user: @user
    )

    assert_equal "keep", updated_skill.references["keep.yml"]
    assert_nil updated_skill.references["delete-me.yml"]
  end

  test "delete_file! cannot delete SKILL.md" do
    skill = SkillManager.create!(
      library: @library,
      name: "Protect Test",
      description: "Testing SKILL.md protection",
      user: @user
    )

    error = assert_raises(ArgumentError) do
      SkillFileManager.delete_file!(
        skill_id: skill.id,
        file_path: "SKILL.md",
        user: @user
      )
    end

    assert_match(/Cannot delete SKILL.md/, error.message)
  end

  test "delete_file! raises for nonexistent file" do
    skill = SkillManager.create!(
      library: @library,
      name: "Delete NotFound",
      description: "Testing delete not found",
      user: @user
    )

    error = assert_raises(ArgumentError) do
      SkillFileManager.delete_file!(
        skill_id: skill.id,
        file_path: "references/nonexistent.yml",
        user: @user
      )
    end

    assert_match(/not found/, error.message)
  end

  # delete_directory! tests
  test "delete_directory! removes a directory and its contents" do
    skill = SkillManager.create!(
      library: @library,
      name: "Delete Dir Test",
      description: "Testing directory delete",
      user: @user
    )

    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "example.yml",
      body: "content",
      user: @user
    )

    updated_skill = SkillFileManager.delete_directory!(
      skill_id: skill.id,
      directory: "references/",
      user: @user
    )

    assert_nil updated_skill.tree["references/"]
    assert_not_nil updated_skill.tree["SKILL.md"]
  end

  test "add_file! announces one change to the tree" do
    skill = SkillManager.create!(library: @library, name: "Add File Skill", description: "Test", user: @user)

    changes = tree_changes do
      SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "test.yml", body: "x", user: @user)
    end

    assert_equal [@library], changes
  end

  test "update_file! and delete_directory! each announce one change to the tree" do
    skill = SkillManager.create!(library: @library, name: "Move File Skill", description: "Test", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "a.md", body: "x", user: @user)

    moved = tree_changes do
      SkillFileManager.update_file!(skill_id: skill.id, original_path: "references/a.md",
        directory: "notes/", filename: "a.md", user: @user)
    end
    removed = tree_changes do
      SkillFileManager.delete_directory!(skill_id: skill.id, directory: "notes/", user: @user)
    end

    assert_equal [@library], moved
    assert_equal [@library], removed
  end

  test "delete_file! announces one change to the tree" do
    skill = SkillManager.create!(library: @library, name: "Delete File Skill", description: "Test", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "todel.yml", body: "x", user: @user)

    changes = tree_changes do
      SkillFileManager.delete_file!(skill_id: skill.id, file_path: "references/todel.yml", user: @user)
    end

    assert_equal [@library], changes
  end

  # The library of each library.tree_changed announced inside the block.
  def tree_changes(&block)
    libraries = []
    subscriber = ->(*, payload) { libraries << payload[:library] }
    ActiveSupport::Notifications.subscribed(subscriber, "library.tree_changed", &block)
    libraries
  end

  # ── The role is asked of what the write touches ──────────────────────────
  #
  # A grant may name one directory of a skill. The file, the directory, or
  # the directory a new file lands in is what RoleGuard is asked about, so
  # such a grant writes there and nowhere else in the skill.

  def skill_with_references
    skill = SkillManager.create!(library: @library, name: "Granted Skill", description: "Test", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "guide.md", body: "one", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "scripts/", filename: "run.sh", body: "echo", user: @user)
    references = Folder.find(skill.id).children.find_by!(name: "references")
    [skill, references]
  end

  test "an editor grant on one directory of a skill writes there" do
    skill, references = skill_with_references
    grant!(@member, references, role: "editor", library_role: "viewer")

    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "new.md", body: "x", user: @member)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/deep/", filename: "more.md", body: "x", user: @member)
    SkillFileManager.update_file!(skill_id: skill.id, original_path: "references/guide.md",
      directory: "references/", filename: "guide.md", body: "two", user: @member)

    assert_equal "two", SkillFileManager.find_file(skill_id: skill.id, path: "references/guide.md").to_facade.body.strip
    assert SkillFileManager.find_file(skill_id: skill.id, path: "references/new.md")
    assert SkillFileManager.find_file(skill_id: skill.id, path: "references/deep/more.md")
  end

  test "a grant on one directory writes nowhere else in the skill" do
    skill, references = skill_with_references
    grant!(@member, references, role: "editor", library_role: "viewer")

    assert_raises(RoleGuard::Refused) do
      SkillFileManager.add_file!(skill_id: skill.id, directory: "", filename: "README.md", body: "x", user: @member)
    end
    assert_raises(RoleGuard::Refused) do
      SkillFileManager.add_file!(skill_id: skill.id, directory: "assets/", filename: "a.md", body: "x", user: @member)
    end
    assert_raises(RoleGuard::Refused) do
      SkillFileManager.update_file!(skill_id: skill.id, original_path: "scripts/run.sh",
        directory: "scripts/", filename: "run.sh", body: "changed", user: @member)
    end
    # Both ends of a move: out of the grant, and into it from outside.
    assert_raises(RoleGuard::Refused) do
      SkillFileManager.update_file!(skill_id: skill.id, original_path: "references/guide.md",
        directory: "scripts/", filename: "guide.md", user: @member)
    end
    assert_raises(RoleGuard::Refused) do
      SkillFileManager.update_file!(skill_id: skill.id, original_path: "scripts/run.sh",
        directory: "references/", filename: "run.sh", user: @member)
    end
    assert SkillFileManager.find_file(skill_id: skill.id, path: "references/guide.md")
    assert SkillFileManager.find_file(skill_id: skill.id, path: "scripts/run.sh")
  end

  test "removing a file or a directory asks the grant on it for a destructive role" do
    skill, references = skill_with_references
    grant = grant!(@member, references, role: "editor", library_role: "viewer")

    assert_raises(RoleGuard::Refused) do
      SkillFileManager.delete_file!(skill_id: skill.id, file_path: "references/guide.md", user: @member)
    end
    assert_raises(RoleGuard::Refused) do
      SkillFileManager.delete_directory!(skill_id: skill.id, directory: "references/", user: @member)
    end

    grant.update!(role: "member")
    assert_raises(RoleGuard::Refused) do
      SkillFileManager.delete_directory!(skill_id: skill.id, directory: "scripts/", user: @member)
    end
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "spare.md", body: "x", user: @member)
    SkillFileManager.delete_file!(skill_id: skill.id, file_path: "references/spare.md", user: @member)
    assert_nil SkillFileManager.find_file(skill_id: skill.id, path: "references/spare.md")

    # The granted directory itself is the skill's, which the grant does not
    # reach: what is in it goes, and it stays.
    assert_raises(RoleGuard::Refused) do
      SkillFileManager.delete_directory!(skill_id: skill.id, directory: "references/", user: @member)
    end
    assert SkillFileManager.find_directory(skill_id: skill.id, path: "references/")
  end
  # A path is resolved by the write, and may name another file by then: the
  # writer says which file it read, and one that took the path is not written.
  test "a write that names the file it read is refused once another file has its path" do
    skill = SkillManager.create!(library: @library, name: "Tide tables", description: "Tides", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "table.yml", body: "high: 6", user: @user)
    opened = SkillFileManager.find_file(skill_id: skill.id, path: "references/table.yml")
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "other.yml", body: "low: 1", user: @user)
    SkillFileManager.delete_file!(skill_id: skill.id, file_path: "references/table.yml", user: @user)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "table.yml", body: "high: 7", user: @user)
    newcomer = SkillFileManager.find_file(skill_id: skill.id, path: "references/table.yml")

    assert_raises(VersionGuard::Stale) do
      SkillFileManager.update_file!(skill_id: skill.id, original_path: "references/table.yml", directory: "references/",
        filename: "table.yml", body: "high: 8", user: @user, base_version: 1, base_item_id: opened.id)
    end

    assert_equal ["high: 7", 1], [newcomer.reload.to_facade.text, newcomer.current_version.version_number]
  end
end
