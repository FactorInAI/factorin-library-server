# frozen_string_literal: true

require "test_helper"

# A SkillVersion is one state of a whole skill: a manifest over its subtree
# and a checksum, append-only like ContentVersion.
#
# The ledger asks nothing of the folder but its id, so the skill here is a
# folder with its SKILL.md written and the manifest pinned by hand, in the
# shape SkillVersioner.build_manifest writes. Writing SKILL.md into a folder
# that is already a skill would record the skill's own version, and indexing
# it would index the skill, both through classes not in the engine yet; the
# folder becomes a skill once its file is written instead.
class SkillVersionTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Skill versions", owner: @user)
    @folder = create_folder!(library: @library, name: "versioned")
    @skill_md = create_note!(library: @library, folder: @folder, name: SkillMd::FILENAME,
      body: SkillMd.build(name: "versioned", description: "d", body: ""), user: @user).item
    @folder.update!(kind: "skill")
  end

  def manifest
    version = @skill_md.current_version
    {@skill_md.name => {
      "content_item_id" => @skill_md.id,
      "version_number" => version.version_number,
      "checksum" => version.checksum
    }}
  end

  def build_version(**overrides)
    pinned = manifest
    SkillVersion.new({
      folder: @folder, version_number: 1, manifest: pinned,
      checksum: Digest::SHA256.hexdigest(pinned.sort.map { |path, entry| [path, entry["checksum"]] }.to_json),
      source: "editor"
    }.merge(overrides))
  end

  test "valid with a manifest, a checksum and a number" do
    assert build_version.valid?
  end

  test "version numbers are unique per skill" do
    build_version.save!
    dup = build_version
    assert_not dup.valid?
    assert dup.errors[:version_number].any?
  end

  test "source must be one of the content version sources" do
    assert_not build_version(source: "carrier-pigeon").valid?
    assert build_version(source: nil).valid?
  end

  test "git_head_commit_sha must look like a commit" do
    assert_not build_version(git_head_commit_sha: "not a sha").valid?
    assert build_version(git_head_commit_sha: "a" * 40).valid?
  end

  test "is append-only" do
    version = build_version.tap(&:save!)
    assert_raises(ActiveRecord::ReadOnlyRecord) { version.update!(source: "mcp") }
  end

  test "restamp_commit! is the one in-place write" do
    version = build_version.tap(&:save!)
    version.restamp_commit!("b" * 40)
    assert_equal "b" * 40, version.reload.git_head_commit_sha
    assert_equal "bbbbbbb", version.short_git_head_commit_sha
    assert version.git_synced?
  end

  test "content_versions resolves the manifest to the pinned rows, keyed by path" do
    version = build_version.tap(&:save!)
    resolved = version.content_versions
    assert_equal ["SKILL.md"], resolved.keys
    assert_equal Skill.facade_from(@folder).skill_md_item.current_version, resolved["SKILL.md"]
    assert_equal ["SKILL.md"], version.paths
  end
end
