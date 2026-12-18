# frozen_string_literal: true

require "test_helper"

# One predicate, every writer — both halves of the library.
#
# ContentItemManager asks before every file write, and FolderManager and
# SkillManager ask too, so a note inside a mirror is protected and so is the
# folder holding it: it cannot be renamed, converted, emptied or deleted.
# Deleting is the one that cannot be undone: the sync restores a file it
# finds changed, but it cannot restore a row it cannot see — both entry points
# scope to Folder.active — so an archived mirror is out of reach of the only
# thing that would bring it back.
#
# Every mutation the place half offers is listed here on purpose. The rule is
# only worth as much as its least-guarded caller, and a new method that
# forgets it is exactly how it breaks.
class MirrorReadOnlyTest < ActiveSupport::TestCase
  setup do
    @user = create_user!("owner")
    @library = create_library!(name: "Mirrored", owner: @user)
    @mirror = Folder.create!(library: @library, name: "mirror")
    @sub = Folder.create!(library: @library, parent: @mirror, name: "docs")
    @note = NoteManager.create!(library: @library, folder: @sub, name: "README.md", body: "upstream",
      user: @user, source: "git", from_git_sync: true).item
    @mirror.create_git_source!(source: "github", source_url: "https://github.com/org/mirror", default_branch: "main")
  end

  # The row is the person's at a mirror root, skill or not: its name, its place
  # and its license. The sync writes a license only when the row has none, so a
  # person's answer survives every sync after it. Below the root the rows are
  # the repository's outright.
  test "the row may be set at a mirror root, a skill root included, and nowhere below" do
    assert_nothing_raised { FolderManager.update!(folder_id: @mirror.id, license: "MIT") }
    assert_equal "MIT", @mirror.reload.license
    assert_raises(MirrorReadOnly::Error) { FolderManager.update!(folder_id: @sub.id, license: "MIT") }
    assert_nil @sub.reload.license

    repo = skill_that_is_the_mirror

    assert_nothing_raised { FolderManager.update!(folder_id: repo.id, license: "See LICENSE.md") }
    assert_equal "See LICENSE.md", repo.reload.license
    # The name too: the manifest's name is forced FROM the folder's on every
    # sync, so a rename converges rather than fighting.
    assert_nothing_raised { FolderManager.update!(folder_id: repo.id, name: "renamed", license: "MIT") }
    assert_equal "renamed", repo.reload.name
  end

  test "a content item under a mirror knows its mirror" do
    assert_equal @mirror, @note.enclosing_mirror
    assert @note.in_mirror?
    assert @note.local_edits_forbidden?
    assert_not @note.rollbackable?
  end

  test "updating a file under a mirror is refused" do
    assert_raises(ContentItemManager::LocalEditsForbiddenError) do
      NoteManager.update!(item_id: @note.id, body: "local", user: @user)
    end
  end

  test "creating a file under a mirror is refused" do
    assert_raises(ContentItemManager::LocalEditsForbiddenError) do
      NoteManager.create!(library: @library, folder: @sub, name: "mine.md", body: "x", user: @user)
    end
  end

  test "destroying a file under a mirror is refused" do
    assert_raises(ContentItemManager::LocalEditsForbiddenError) do
      NoteManager.destroy!(item_id: @note.id)
    end
  end

  test "the sync is the one writer that gets through" do
    assert_nothing_raised do
      NoteManager.update!(item_id: @note.id, body: "newer upstream", user: nil, source: "git", from_git_sync: true)
    end
    assert_equal "newer upstream\n", @note.reload.current_payload["body"]
  end

  test "per-file rollback is refused under a mirror" do
    NoteManager.update!(item_id: @note.id, body: "v2", source: "git", from_git_sync: true)
    assert_raises(ContentItemRestorer::RollbackError) do
      ContentItemRestorer.call(content_item: @note, target_version_number: 1, user: @user)
    end
  end

  # ── The place half ────────────────────────────────────────────────────────

  test "every folder mutation inside a mirror is refused" do
    skill = Folder.create!(library: @library, parent: @mirror, name: "a-skill", kind: "skill")
    NoteManager.create!(library: @library, folder: skill, name: "SKILL.md", body: "x",
      user: @user, source: "git", from_git_sync: true)

    assert_raises(MirrorReadOnly::Error) { FolderManager.archive!(folder_id: @sub.id) }
    assert_raises(MirrorReadOnly::Error) { FolderManager.update!(folder_id: @sub.id, name: "renamed") }
    assert_raises(MirrorReadOnly::Error) { FolderManager.convert_to_skill!(folder_id: @sub.id) }
    assert_raises(MirrorReadOnly::Error) { FolderManager.convert_to_folder!(folder_id: skill.id) }
    assert_raises(MirrorReadOnly::Error) { FolderManager.create!(library: @library, name: "new", parent: @mirror) }
    assert_raises(MirrorReadOnly::Error) { SkillManager.archive!(skill_id: skill.id) }
    assert_raises(MirrorReadOnly::Error) { SkillManager.destroy!(skill_id: skill.id) }
    assert_raises(MirrorReadOnly::Error) { SkillManager.create!(library: @library, name: "n", description: "d", folder: @mirror) }
    assert_raises(MirrorReadOnly::Error) { SkillFileManager.add_file!(skill_id: skill.id, directory: "refs/", filename: "a.md", body: "x") }
    assert_raises(MirrorReadOnly::Error) { SkillFileManager.delete_file!(skill_id: skill.id, file_path: "refs/a.md") }
    assert_raises(MirrorReadOnly::Error) { SkillFileManager.delete_directory!(skill_id: skill.id, directory: "refs") }
  end

  # The mirror's own row is the person's. They made the folder and pointed it
  # at a repository; renaming or moving it changes nothing the sync writes,
  # and archiving it is how a mirror is removed — it leaves Folder.active and
  # the sync jobs stop seeing it.
  test "the mirror's own row can be renamed, moved and archived" do
    free = Folder.create!(library: @library, name: "free")

    assert_nothing_raised { FolderManager.update!(folder_id: @mirror.id, name: "vendor") }
    assert_equal "vendor/docs", @sub.reload.path, "the subtree follows the rename"
    assert_nothing_raised { FolderManager.move_to_folder!(folder_id: @mirror.id, folder: free) }
    assert_equal "free/vendor/docs", @sub.reload.path

    assert_includes Folder.active.mirrors, @mirror.reload
    assert_nothing_raised { FolderManager.archive!(folder_id: @mirror.id) }
    assert @mirror.reload.is_archived
    assert @sub.reload.is_archived, "the whole mirror goes with it"
    assert_not_includes Folder.active.mirrors, @mirror
  end

  # A skill that is itself the mirror — a single-skill repository — is a mirror
  # root like any other: its row is the person's, and it can be renamed as well
  # as removed. Its manifest is still the repository's, which is
  # #contents_mirrored? and SkillManager's business, not this one.
  test "a skill that is the mirror can be renamed and removed" do
    repo = skill_that_is_the_mirror(name: "solo-skill")

    assert_not repo.local_edits_forbidden?, "the row is the person's"
    assert repo.contents_mirrored?, "its files are still the repository's"
    assert repo.removable_locally?
    assert_nothing_raised { FolderManager.update!(folder_id: repo.id, name: "renamed-solo") }
    assert_equal "renamed-solo", repo.reload.name
    assert_nothing_raised { SkillManager.archive!(skill_id: repo.id) }
    assert repo.reload.is_archived
  end

  # And still nothing lands in it: the root's contents are the repository's,
  # whatever its own row is.
  test "nothing is created in or moved into the mirror's root" do
    free = Folder.create!(library: @library, name: "free")

    assert_raises(MirrorReadOnly::Error) { FolderManager.create!(library: @library, name: "new", parent: @mirror) }
    assert_raises(ContentItemManager::LocalEditsForbiddenError) do
      NoteManager.create!(library: @library, folder: @mirror, name: "mine.md", body: "x", user: @user)
    end
    assert_raises(MirrorReadOnly::Error) { FolderManager.move_to_folder!(folder_id: free.id, folder: @mirror) }
    assert_raises(MirrorReadOnly::Error) { SkillManager.create!(library: @library, name: "n", description: "d", folder: @mirror) }
  end

  # The one deliberate exception, asserted so it stays deliberate: a mirror
  # owns the manifest and the files, not what the folder row says about the
  # skill. The license is a folder column that survives a sync
  # untouched. What is refused is the
  # manifest — which is what upstream would overwrite.
  test "a mirrored skill's own metadata is still editable" do
    skill = Folder.create!(library: @library, parent: @mirror, name: "a-skill", kind: "skill")
    NoteManager.create!(library: @library, folder: skill, name: "SKILL.md",
      body: "---\nname: a-skill\ndescription: d\n---\n", user: @user, source: "git", from_git_sync: true)

    assert_nothing_raised { SkillManager.update!(skill_id: skill.id, license: "MIT License", source: "system") }
    assert_raises(ArgumentError) { SkillManager.update!(skill_id: skill.id, description: "local", source: "system") }
  end

  # The model, not just the service: a host's own surface may archive the row
  # directly, so a rule living only in FolderManager is a rule that surface
  # walks past.
  test "archiving the model directly is refused too" do
    assert_raises(MirrorReadOnly::Error) { @sub.archive! }
    assert_not @sub.reload.is_archived
  end

  # Both ends of a move. Out of a mirror would take the repository's files
  # somewhere the sync no longer manages them; into one puts local content
  # where the next sync deletes it.
  test "a move neither leaves a mirror nor enters one" do
    free = Folder.create!(library: @library, name: "free")

    assert_raises(MirrorReadOnly::Error) { FolderManager.move_to_folder!(folder_id: @sub.id, folder: free) }
    assert_raises(MirrorReadOnly::Error) { FolderManager.move_to_folder!(folder_id: free.id, folder: @mirror) }
  end

  test "the sync is the one writer that gets through the place half too" do
    assert_nothing_raised do
      FolderManager.update!(folder_id: @sub.id, name: "renamed-upstream", from_git_sync: true)
      FolderManager.archive!(folder_id: @sub.id, from_git_sync: true)
    end
  end

  # SkillDiscovery runs on every sync and converts folders both ways. If it
  # could not, a mirror would stop discovering skills — which is the way a
  # guard like this breaks a product quietly.
  test "SkillDiscovery still converts inside a mirror" do
    NoteManager.create!(library: @library, folder: @sub, name: "SKILL.md",
      body: "---\nname: docs\ndescription: d\n---\n", user: @user, source: "git", from_git_sync: true)

    assert_nothing_raised { SkillDiscovery.discover!(@mirror) }
    assert_predicate @sub.reload, :skill?
  end

  # A listing draws a page of index rows and cannot climb the folder tree once
  # per row, so the indexer stamps the answer into `source` at write time.
  # Same question, same word, one query.
  # The stamp is applied when the row is written, which is the right time:
  # a mirror is pointed at a repository and *then* synced, so every file it
  # holds is indexed with the source already in place. This setup builds the
  # two in the other order, so it re-indexes to stand where a sync would.
  test "an index row answers read_only? without walking the tree" do
    free = NoteManager.create!(library: @library, name: "Free.md", body: "x", user: @user).item
    @note.rebuild_index!

    assert @note.reload.index.read_only?, "a row under a mirror"
    assert_not free.index.read_only?, "a row outside any mirror"
  end

  test "a file outside the mirror is untouched by the rule" do
    free = NoteManager.create!(library: @library, name: "Free.md", body: "x", user: @user).item
    assert_not free.local_edits_forbidden?
    assert_nothing_raised { NoteManager.update!(item_id: free.id, body: "y", user: @user) }
  end

  test "a folder outside the mirror is untouched by the rule" do
    free = Folder.create!(library: @library, name: "free")

    assert_nothing_raised do
      FolderManager.update!(folder_id: free.id, name: "renamed")
      FolderManager.create!(library: @library, name: "child", parent: free.reload)
      FolderManager.archive!(folder_id: free.id)
    end
  end

  # ── What the tree offers ──────────────────────────────────────────────────
  #
  # The rule is enforced above, but a menu that offers Delete on a mirrored
  # skill invites a click that is then refused. So the tree marks the subtree
  # read_only, and a host's menu withholds every writing action.

  test "the tree marks everything under a mirror read_only, and the mirror as taking nothing" do
    skill = Folder.create!(library: @library, parent: @mirror, name: "a-skill", kind: "skill")
    NoteManager.create!(library: @library, folder: skill, name: "SKILL.md", body: "x",
      user: @user, source: "git", from_git_sync: true)
    free = Folder.create!(library: @library, name: "free")
    NoteManager.create!(library: @library, folder: free, name: "Mine.md", body: "x", user: @user)

    # A file's answer is its folder's (`files`): its own node says nothing
    # about who is looking.
    flags = {}
    collect = ->(node, folder = nil) {
      flags[node[:name]] = (node[:type] == :file) ? folder[:files][:read_only] : node[:read_only]
      (node[:children] || []).each { collect.call(it, node) }
    }
    collect.call(LibraryFolderTreeBuilder.new(library: @library).build)

    assert_not flags["mirror"], "the mirror's own row is the person's"
    assert flags["docs"], "a folder under it"
    assert flags["README.md"], "a file under it"
    assert flags["a-skill"], "a skill under it"
    assert flags["SKILL.md"], "a file inside that skill"
    assert_not flags["free"], "a folder outside any mirror"
    assert_not flags["Mine.md"], "a file outside any mirror"

    accepts = {}
    collect_accepts = ->(node) {
      accepts[node[:name]] = node[:accepts_children] if node.key?(:accepts_children)
      (node[:children] || []).each { collect_accepts.call(it) }
    }
    collect_accepts.call(LibraryFolderTreeBuilder.new(library: @library).build)
    assert_equal false, accepts["mirror"], "nothing lands in the mirror"
    assert_equal false, accepts["docs"]
    assert_equal true, accepts["free"]
  end

  # The write paths that do not go through a manager converge on
  # ContentVersionImporter, which asks too, or a mirrored note would be
  # rewritable through them while the editor and every manager refused the
  # same edit.
  test "versioning a mirrored file through the importer is refused" do
    assert_raises(MirrorReadOnly::Error) do
      ContentVersionImporter.call(content_item: @note, payload: {"body" => "local"}, user: @user)
    end

    assert_equal "upstream", @note.reload.current_version.payload["body"].strip
  end

  test "the importer still writes a file outside any mirror" do
    free = NoteManager.create!(library: @library, name: "Free.md", body: "x", user: @user).item

    assert_nothing_raised do
      ContentVersionImporter.call(content_item: free, payload: {"body" => "y"}, user: @user)
    end
  end

  private

  def skill_that_is_the_mirror(name: "a-skill")
    repo = Folder.create!(library: @library, name: name, kind: "skill")
    NoteManager.create!(library: @library, folder: repo, name: "SKILL.md",
      body: "---\nname: #{name}\ndescription: d\n---\n", user: @user, source: "git", from_git_sync: true)
    repo.create_git_source!(source: "github", source_url: "https://github.com/org/#{name}", default_branch: "main")
    repo.reload
  end
end
