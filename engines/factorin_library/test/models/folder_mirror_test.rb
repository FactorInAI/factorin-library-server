# frozen_string_literal: true

require "test_helper"

# A mirror is a folder whose git source is a GitHub repository. Two rules,
# both the shape of "a skill cannot live inside a skill": mirrors do not
# nest, and everything under one is the repository's, not the person's.
class FolderMirrorTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Mirrors", owner: @owner)
    @root = Folder.create!(library: @library, name: "vendor")
    @mirror = Folder.create!(library: @library, parent: @root, name: "cloudflare-skills")
    @mirror.create_git_source!(source: "github", source_url: "https://github.com/cloudflare/skills", default_branch: "main")
    @inside = Folder.create!(library: @library, parent: @mirror, name: "web-perf")
  end

  test "mirror? is true only for the folder that carries the source" do
    assert @mirror.mirror?
    assert_not @inside.mirror?
    assert_not @root.mirror?
  end

  test "a local source does not make a mirror" do
    local = Folder.create!(library: @library, name: "local")
    local.create_git_source!(source: "local")
    assert_not local.mirror?
    assert_not local.in_mirror?
  end

  # One rule, and the seam is the mirror's root: the row above it, the
  # repository below. A skill that is itself the mirror is not excepted — the
  # manifest's name is forced FROM the folder's on every sync, so there is
  # nothing for an exception to protect.
  test "the row is the person's at a mirror root, skill or not, and the repository's below it" do
    assert_not @root.local_edits_forbidden?
    assert_not @mirror.local_edits_forbidden?
    assert @inside.local_edits_forbidden?

    skill_mirror = Folder.create!(library: @library, name: "single-skill", kind: "skill")
    skill_mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/single-skill", default_branch: "main")
    assert_not skill_mirror.local_edits_forbidden?, "its name, place and license are the person's"
    assert skill_mirror.contents_mirrored?, "its files, the manifest included, are the repository's"
    assert skill_mirror.removable_locally?
  end

  test "license_source names the folder an inherited license comes from" do
    @root.update!(license: "MIT")
    assert_equal @root, @inside.license_source
    assert_equal "MIT", @inside.effective_license
    assert_nil Folder.create!(library: @library, name: "loose").license_source

    @mirror.update!(license: "Apache-2.0")
    assert_equal @mirror, @mirror.license_source
    assert_equal @mirror, @inside.license_source
  end

  test "enclosing_mirror walks up to the mirror, and is nil outside one" do
    assert_equal @mirror, @mirror.enclosing_mirror
    assert_equal @mirror, @inside.enclosing_mirror
    assert_nil @root.enclosing_mirror
    assert @inside.in_mirror?
    assert_not @root.in_mirror?
  end

  # Two questions. The mirror's own row is the person's; everything under it
  # is the repository's; and nothing lands in either.
  test "local edits are forbidden under a mirror, and the mirror's own row is the person's" do
    assert_not @mirror.local_edits_forbidden?
    assert @inside.local_edits_forbidden?
    assert_not @root.local_edits_forbidden?

    assert @mirror.contents_mirrored?
    assert @inside.contents_mirrored?
    assert_not @root.contents_mirrored?
  end

  test "descendant_mirrors finds the mirrors below a folder" do
    assert_equal [@mirror], @root.descendant_mirrors.to_a
    assert_empty @mirror.descendant_mirrors
  end

  test "a folder inside a mirror cannot get a source of its own" do
    source = @inside.build_git_source(source: "github", source_url: "https://github.com/org/other", default_branch: "main")
    assert_not source.valid?
    assert_match(/cannot nest/, source.errors[:base].join)
  end

  test "a folder that holds a mirror cannot become one" do
    source = @root.build_git_source(source: "github", source_url: "https://github.com/org/other", default_branch: "main")
    assert_not source.valid?
    assert_match(/already contains a mirror/, source.errors[:base].join)
  end

  test "a mirror cannot be moved under another mirror" do
    other = Folder.create!(library: @library, name: "other")
    other.create_git_source!(source: "github", source_url: "https://github.com/org/other", default_branch: "main")

    other.parent = @inside
    assert_not other.valid?
    assert other.errors[:parent].any?
  end

  test "a folder holding a mirror cannot be moved under a mirror either" do
    other = Folder.create!(library: @library, name: "other")
    other.create_git_source!(source: "github", source_url: "https://github.com/org/other", default_branch: "main")

    @root.parent = other
    assert_not @root.valid?
  end

  test "mirrors scope lists the folders with a GitHub source; auto_synced_mirrors the ones kept in sync" do
    assert_includes Folder.mirrors, @mirror
    assert_not_includes Folder.mirrors, @inside
    assert_empty Folder.auto_synced_mirrors.where(id: @mirror.id)

    @mirror.git_source.update!(auto_sync: true)
    assert_includes Folder.auto_synced_mirrors, @mirror
  end

  # Recording a version is SkillVersioner's, which is not in the engine yet.
  test "current_skill_version is the newest ledger row" do
    skill = create_skill!(library: @library, name: "ledger", description: "d", user: @owner)
    assert_nil skill.current_skill_version
    SkillVersioner.record!(skill, source: "editor")
    assert_equal 1, skill.current_skill_version.version_number
  end
end
