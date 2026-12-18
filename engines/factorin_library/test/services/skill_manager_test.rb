require "test_helper"

# SkillManager, the write path for a skill: the folder and its SKILL.md
# together. What a host redraws after a write is announced through
# LibraryChanges, so the redraw cases listen there.
class SkillManagerTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Skills", owner: @user)
  end

  # Create tests
  test "create! creates a skill folder with correct attributes" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "A test skill",
      user: @user
    )

    folder = skill.folder
    assert_equal "skill", folder.kind
    assert_equal "test-skill", folder.name
    assert_equal "test-skill", skill.name
    assert_equal @library, folder.library
  end

  test "create! auto-generates SKILL.md with frontmatter" do
    skill = SkillManager.create!(
      library: @library,
      name: "My API Skill",
      description: "Handles API calls",
      body: "# Implementation\n\nDoes API things",
      user: @user
    )

    # Verify SKILL.md was generated correctly
    skill_md = skill.tree["SKILL.md"]
    assert_includes skill_md, "name: my-api-skill"
    assert_includes skill_md, "description: Handles API calls"
    assert_includes skill_md, "# Implementation"
    assert_includes skill_md, "Does API things"
  end

  test "create! allows empty body (optional)" do
    skill = SkillManager.create!(
      library: @library,
      name: "Minimal Skill",
      description: "Just a description",
      user: @user
    )

    assert_equal "minimal-skill", skill.name
    assert_equal "Just a description", skill.description
  end

  test "create! requires name" do
    error = assert_raises(ArgumentError) do
      SkillManager.create!(
        library: @library,
        name: "",
        description: "A test skill",
        user: @user
      )
    end

    assert_match(/Name is required/, error.message)
  end

  test "create! requires description" do
    error = assert_raises(ArgumentError) do
      SkillManager.create!(
        library: @library,
        name: "Test Skill",
        description: "",
        user: @user
      )
    end

    assert_match(/Description is required/, error.message)
  end

  test "create! kebab-normalizes the name" do
    skill = SkillManager.create!(
      library: @library,
      name: "My Custom Skill",
      description: "A test",
      user: @user
    )

    assert_equal "my-custom-skill", skill.name
  end

  test "create! raises when a skill with the same name already exists at the same level" do
    SkillManager.create!(library: @library, name: "Test Skill", description: "First one", user: @user)

    error = assert_raises(ActiveRecord::RecordInvalid) do
      SkillManager.create!(library: @library, name: "Test Skill", description: "Second one", user: @user)
    end

    assert_match(/already taken/, error.message)
  end

  test "create! allows the same name in different libraries" do
    other_user = create_user!("other")
    library_two = create_library!(name: "Other Skills", owner: other_user)

    skill1 = SkillManager.create!(library: @library, name: "Test Skill", description: "First", user: @user)
    skill2 = SkillManager.create!(library: library_two, name: "Test Skill", description: "Second", user: other_user)

    # Same name allowed in different libraries
    assert_equal skill1.name, skill2.name
    refute_equal skill1.id, skill2.id
  end

  test "create! nests the skill folder under the given folder" do
    parent = Folder.create!(library: @library, name: "custom-skills")

    skill = SkillManager.create!(
      library: @library,
      name: "Nested Skill",
      description: "Nested under a folder",
      folder: parent,
      user: @user
    )

    assert_equal parent.id, skill.folder.parent_id
    assert_equal "custom-skills/nested-skill", skill.path
  end

  # A skill has one name, and it is the folder's. The manifest carries it and
  # nothing else that names the skill — a second, prettier name would be one
  # more thing to keep in step with the one every installer keys on.
  test "the manifest names the skill after its folder, and carries no label" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test-Driven Development",
      description: "Red, green, refactor",
      user: @user
    )

    assert_equal "test-driven-development", skill.name
    assert_equal skill.name, skill.label
    assert_includes skill.files["SKILL.md"], "name: test-driven-development"
    refute_includes skill.files["SKILL.md"], "label:"
  end

  test "create! creates SkillIndex entry" do
    skill = SkillManager.create!(
      library: @library,
      name: "Indexed Skill",
      description: "Should be indexed",
      user: @user
    )

    index = SkillIndex.find_by(folder_id: skill.id)
    assert_not_nil index
    assert_equal skill.id, index.folder_id
    assert_equal @library, index.library
    assert_equal "indexed-skill", index.name
    assert_equal "Should be indexed", index.description
  end

  test "create! creates a ContentVersion for SKILL.md with the correct payload" do
    skill = SkillManager.create!(
      library: @library,
      name: "Version Test",
      description: "Testing versions",
      user: @user
    )

    item = skill.skill_md_item
    version = item.current_version
    assert_equal 1, version.version_number
    assert_equal NoteSchemaV1::VERSION, version.schema_version
    assert_includes version.payload["body"], "name: version-test"
  end

  test "create! runs in transaction" do
    initial_folder_count = @library.folders.count

    assert_raises(ArgumentError) do
      SkillManager.create!(
        library: @library,
        name: "",  # Invalid: empty name
        description: "Test",
        user: @user
      )
    end

    assert_equal initial_folder_count, @library.folders.count
  end

  # Update tests
  test "update! updates the name and reallocates the folder path" do
    skill = SkillManager.create!(
      library: @library,
      name: "Original Title",
      description: "Original description",
      user: @user
    )

    updated_skill = SkillManager.update!(
      skill_id: skill.id,
      name: "New Title",
      user: @user
    )

    assert_equal "new-title", updated_skill.name
    assert_equal 2, updated_skill.skill_md_item.current_version.version_number
  end

  test "update! preserves name when only description changes" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "Original description",
      user: @user
    )

    original_name = skill.name

    updated_skill = SkillManager.update!(
      skill_id: skill.id,
      description: "Updated description",
      user: @user
    )

    assert_equal original_name, updated_skill.name
    assert_equal "Updated description", updated_skill.description
    assert_equal 2, updated_skill.skill_md_item.current_version.version_number
  end

  test "update! preserves name when only body changes" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "A description",
      body: "Original body",
      user: @user
    )

    original_name = skill.name

    updated_skill = SkillManager.update!(
      skill_id: skill.id,
      body: "Updated body content",
      user: @user
    )

    assert_equal original_name, updated_skill.name
    assert_includes updated_skill.body, "Updated body content"
    assert_equal 2, updated_skill.skill_md_item.current_version.version_number
  end

  test "update! raises when renaming to a name already taken by a sibling" do
    SkillManager.create!(
      library: @library,
      name: "Existing Skill",
      description: "First",
      user: @user
    )

    skill2 = SkillManager.create!(
      library: @library,
      name: "Other Skill",
      description: "Second",
      user: @user
    )

    assert_raises(ActiveRecord::RecordInvalid) do
      SkillManager.update!(
        skill_id: skill2.id,
        name: "Existing Skill",
        user: @user
      )
    end
  end

  test "update! updates SkillIndex" do
    skill = SkillManager.create!(
      library: @library,
      name: "Original",
      description: "Original description",
      user: @user
    )

    SkillManager.update!(
      skill_id: skill.id,
      name: "Updated Title",
      description: "Updated description",
      user: @user
    )

    index = SkillIndex.find_by(folder_id: skill.id)
    assert_equal "updated-title", index.name
    assert_equal "Updated description", index.description
  end

  test "update! does not create version if no changes" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "A description",
      user: @user
    )

    # Update with no params
    updated_skill = SkillManager.update!(
      skill_id: skill.id,
      user: @user
    )

    # Should still be version 1
    assert_equal 1, updated_skill.skill_md_item.content_versions.count
  end

  test "update! with skip_version folds the change into the current version" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "A description",
      user: @user
    )
    assert_equal 1, skill.skill_md_item.current_version.version_number

    updated_skill = SkillManager.update!(
      skill_id: skill.id,
      license: "MIT License",
      skip_version: true,
      source: "system"
    )

    # Same version number — the license change folded into version 1 in place.
    assert_equal 1, updated_skill.skill_md_item.content_versions.count
    assert_equal 1, updated_skill.skill_md_item.current_version.version_number
    assert_equal "MIT License", updated_skill.license
  end

  test "update! with skip_version bypasses the git-source local-edit lock" do
    skill = SkillManager.create!(
      library: @library,
      name: "Git Skill",
      description: "A description",
      user: @user
    )
    skill.folder.create_git_source!(
      source: "github",
      source_url: "https://github.com/org/git-skill",
      default_branch: "main"
    )
    # #contents_mirrored?, not #local_edits_forbidden?: the row of a skill that
    # is the mirror belongs to the person, and it is the manifest — a file in
    # the skill — that the lock below refuses.
    assert skill.folder.reload.contents_mirrored?
    assert_not skill.folder.local_edits_forbidden?

    # A license is the folder's, not the manifest's, so setting one on a
    # git-sourced skill is not an edit to upstream content and is allowed.
    # What the lock refuses is the manifest itself.
    assert_raises(ArgumentError) do
      SkillManager.update!(skill_id: skill.id, description: "Local edit", source: "system")
    end

    SkillManager.update!(skill_id: skill.id, license: "MIT License", source: "system")
    assert_equal "MIT License", Skill.load(skill.id).license

    updated_skill = SkillManager.update!(
      skill_id: skill.id,
      description: "Admin edit",
      skip_version: true,
      source: "system"
    )
    assert_equal "Admin edit", updated_skill.description
    assert_equal 1, updated_skill.skill_md_item.current_version.version_number
  end

  test "update! treats a resubmitted unchanged name as a no-op" do
    skill = SkillManager.create!(
      library: @library, name: "Stable", description: "x", body: "v1", user: @user
    )
    base_version = skill.skill_md_item.current_version.version_number

    # Posting the current name (as the editor always does) must not bump the
    # version when nothing else changed.
    SkillManager.update!(skill_id: skill.id, name: "stable", user: @user)

    assert_equal base_version, skill.skill_md_item.reload.current_version.version_number
  end

  # The manifest is moved away and another put in its place between the
  # moment a save finds it and the moment it holds it.
  # `unseen_by_cache` leaves the query cache as it was, the way another
  # request's write does: one made on this connection would clear it.
  def replacing_manifest_before_hold(skill, unseen_by_cache: false)
    hold = VersionGuard.method(:hold!)
    replaced = false
    swap = lambda do |item, base_version = nil|
      unless replaced
        replaced = true
        ContentItem.uncached(dirties: !unseen_by_cache) do
          item.update_columns(name: "Moved away.md")
          create_note!(library: @library, folder: skill.folder, name: SkillMd::FILENAME, user: @user,
            body: SkillMd.build(name: skill.name, description: "the replacement", body: "theirs"))
        end
      end
      hold.call(item, base_version)
    end
    VersionGuard.stub(:hold!, swap) { yield }
  end

  test "update! does not write over a manifest that replaced the one it read" do
    skill = SkillManager.create!(library: @library, name: "Swapped", description: "x", body: "v1", user: @user)
    read = skill.skill_md_item

    # The refusal undoes everything its transaction did, the replacement
    # with it, so what it refused is read from the error: the manifest it
    # named is the one that took the place of the one read.
    refusal = replacing_manifest_before_hold(skill) do
      assert_raises(VersionGuard::Stale) do
        SkillManager.update!(skill_id: skill.id, user: @user, body: "mine", base_version: 1, base_item_id: read.id)
      end
    end

    assert_not_equal read.id, refusal.content_item.id
    assert_includes refusal.current_version.payload["body"], "theirs"
    assert_equal 1, read.content_versions.count
    assert_not_includes read.reload.current_payload["body"], "mine"
  end

  test "update! that names no version writes the manifest there now, not the one moved away" do
    skill = SkillManager.create!(library: @library, name: "Swapped", description: "x", body: "v1", user: @user)
    read = skill.skill_md_item

    replacing_manifest_before_hold(skill) do
      SkillManager.update!(skill_id: skill.id, user: @user, body: "mine")
    end

    replacement = skill.folder.content_items.active.find_by!(name: SkillMd::FILENAME)
    assert_not_equal read.id, replacement.id
    assert_includes replacement.current_payload["body"], "mine"
    assert_equal 1, read.content_versions.count
    assert_equal 1, skill.folder.content_items.active.where(name: SkillMd::FILENAME).count
  end

  # A request's query cache holds the first look for the manifest, and
  # another request's move does not clear it.
  test "update! that names no version finds the replacement past the query cache" do
    skill = SkillManager.create!(library: @library, name: "Swapped", description: "x", body: "v1", user: @user)
    read = skill.skill_md_item

    ContentItem.cache do
      replacing_manifest_before_hold(skill, unseen_by_cache: true) do
        SkillManager.update!(skill_id: skill.id, user: @user, body: "mine")
      end
    end

    replacement = skill.folder.content_items.active.find_by!(name: SkillMd::FILENAME)
    assert_not_equal read.id, replacement.id
    assert_includes replacement.current_payload["body"], "mine"
    assert_equal 1, read.content_versions.count
  end

  test "update! that names no version is refused when the manifest keeps being moved away" do
    skill = SkillManager.create!(library: @library, name: "Swapped", description: "x", body: "v1", user: @user)
    hold = VersionGuard.method(:hold!)
    moving_now = false
    moving = lambda do |item, base_version = nil|
      unless moving_now
        moving_now = true
        item.update_columns(name: "Moved away #{SecureRandom.hex(4)}.md")
        create_note!(library: @library, folder: skill.folder, name: SkillMd::FILENAME, user: @user,
          body: SkillMd.build(name: skill.name, description: "the replacement", body: "theirs"))
        moving_now = false
      end
      hold.call(item, base_version)
    end

    VersionGuard.stub(:hold!, moving) do
      assert_raises(VersionGuard::Stale) { SkillManager.update!(skill_id: skill.id, user: @user, body: "mine") }
    end
  end

  test "restate_name! writes the folder's name and keeps the rest of the manifest as it is under the hold" do
    skill = SkillManager.create!(library: @library, name: "Renamed", description: "x", body: "v1", user: @user,
      extra_frontmatter: {"metadata" => {"owner" => "first"}})
    manifest = skill.skill_md_item
    stale = SkillMd.build(name: "another-name", description: "x", body: "v1",
      extra_frontmatter: {"metadata" => {"owner" => "first"}})
    NoteManager.update!(item_id: manifest.id, user: @user, body: stale)
    # A change to the frontmatter that lands after a caller looked and
    # before the manifest is held.
    hold = VersionGuard.method(:hold!)
    edited = false
    edit = lambda do |item, base_version = nil|
      unless edited
        edited = true
        NoteManager.update!(item_id: manifest.id, user: @user, body: stale.sub("owner: first", "owner: second"))
      end
      hold.call(item, base_version)
    end

    VersionGuard.stub(:hold!, edit) { SkillManager.restate_name!(skill_id: skill.id, user: @user) }

    frontmatter = Skill.facade_from(skill.folder.reload).frontmatter
    assert_equal "renamed", frontmatter["name"]
    assert_equal "second", frontmatter.dig("metadata", "owner")
  end

  test "restate_name! writes nothing when the manifest already says the folder's name" do
    skill = SkillManager.create!(library: @library, name: "Agreed", description: "x", body: "v1", user: @user)

    assert_no_difference -> { skill.skill_md_item.content_versions.count } do
      SkillManager.restate_name!(skill_id: skill.id, user: @user)
    end
  end

  test "update! raises RecordNotFound when the folder is not a skill" do
    plain_folder = Folder.create!(library: @library, name: "plain-folder")

    assert_raises(ActiveRecord::RecordNotFound) do
      SkillManager.update!(skill_id: plain_folder.id, name: "New Title", user: @user)
    end
  end

  # Destroy tests
  test "destroy! removes the skill folder" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "To be deleted",
      user: @user
    )

    skill_id = skill.id

    SkillManager.destroy!(skill_id: skill_id)

    assert_nil Folder.find_by(id: skill_id)
  end

  test "destroy! removes associated content items and versions" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "To be deleted",
      user: @user
    )

    skill_id = skill.id
    item_id = skill.skill_md_item.id
    version_ids = skill.skill_md_item.content_versions.pluck(:id)

    SkillManager.destroy!(skill_id: skill_id)

    assert_nil ContentItem.find_by(id: item_id)
    assert_empty ContentVersion.where(id: version_ids)
  end

  test "destroy! raises RecordNotFound when the folder is not a skill" do
    plain_folder = Folder.create!(library: @library, name: "plain-folder")

    assert_raises(ActiveRecord::RecordNotFound) do
      SkillManager.destroy!(skill_id: plain_folder.id)
    end
  end

  # Directory-nesting tests
  test "create! nesting under a folder uses only the basename as the SKILL.md name" do
    parent = Folder.create!(library: @library, name: "test")

    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "A skill in a subdirectory",
      folder: parent,
      user: @user
    )

    assert_equal "test/test-skill", skill.path
    skill_md = skill.tree["SKILL.md"]
    assert_includes skill_md, "name: test-skill"
    refute_includes skill_md, "name: test/test-skill"
  end

  test "move_to_folder! keeps the basename as the SKILL.md name after moving" do
    skill = SkillManager.create!(
      library: @library,
      name: "Test Skill",
      description: "A skill",
      user: @user
    )
    parent = Folder.create!(library: @library, name: "test")

    updated = SkillManager.move_to_folder!(skill_id: skill.id, folder: parent)

    assert_equal "test/test-skill", updated.path
    skill_md = updated.tree["SKILL.md"]
    assert_includes skill_md, "name: test-skill"
    refute_includes skill_md, "name: test/test-skill"
  end

  # update! tree preservation test
  test "update! preserves existing tree files when updating SKILL.md" do
    skill = SkillManager.create!(
      library: @library,
      name: "Tree Preserve",
      description: "Test tree preservation",
      user: @user
    )

    # Add a file to the tree
    SkillFileManager.add_file!(
      skill_id: skill.id,
      directory: "references/",
      filename: "example.yml",
      body: "key: value",
      user: @user
    )

    # Now update the skill description (which triggers SKILL.md rebuild)
    updated_skill = SkillManager.update!(
      skill_id: skill.id,
      description: "Updated description",
      user: @user
    )

    # The reference file should still be there
    assert_equal "key: value", updated_skill.references["example.yml"]
    assert_equal "Updated description", updated_skill.description
  end

  # ── Tree changes ─────────────────────────────────────────────────────────────

  test "create! announces a tree change for the library" do
    events = library_changes do
      SkillManager.create!(library: @library, name: "Broadcast Skill", description: "Test", user: @user)
    end

    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
  end

  test "update! announces a tree change" do
    skill = SkillManager.create!(library: @library, name: "Node Replace Skill", description: "Initial", user: @user)

    events = library_changes do
      SkillManager.update!(skill_id: skill.id, description: "Updated", user: @user)
    end

    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
  end

  test "archive! announces a tree change" do
    skill = SkillManager.create!(library: @library, name: "Archive Skill", description: "Test", user: @user)

    events = library_changes do
      SkillManager.archive!(skill_id: skill.id)
    end

    assert_equal 1, events.count { it[0] == "library.tree_changed" }
  end

  test "move_to_folder! announces a tree change" do
    skill = SkillManager.create!(library: @library, name: "Move Skill", description: "Test", user: @user)
    parent = Folder.create!(library: @library, name: "move-target")

    events = library_changes do
      SkillManager.move_to_folder!(skill_id: skill.id, folder: parent)
    end

    tree_changes = events.select { it[0] == "library.tree_changed" }
    assert_equal 1, tree_changes.size
    assert_equal @library, tree_changes.first[1][:library]
  end

  # The one canonical-form case that needs a row: what create! persists is
  # already canonical, so the first local edit diffs only against real changes.
  test "SkillMd.canonicalize is a no-op on what create! persists" do
    skill = SkillManager.create!(
      library: @library, name: "My Skill", description: "Does things",
      body: "# Heading\n\ntext", user: @user
    )
    persisted = skill.tree["SKILL.md"]

    assert_equal persisted, SkillMd.canonicalize(persisted)
  end

  private

  # The LibraryChanges events published while the block runs, as
  # [name, payload] pairs.
  def library_changes(&block)
    events = []
    callback = ->(name, _started, _finished, _id, payload) { events << [name, payload] }
    ActiveSupport::Notifications.subscribed(callback, /\Alibrary\./, &block)
    events
  end
end
