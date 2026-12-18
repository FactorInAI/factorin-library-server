# frozen_string_literal: true

require "test_helper"

# A folder put back the way it was at a point in time: each file at the
# version it had then, what was archived since back, what was created since
# archived, and a plan that says so before anything changes.
class FolderRestorerTest < ActiveSupport::TestCase
  # Two days ago the folder is made and filled; yesterday is the moment
  # restored to; today it is changed in every way a restore undoes.
  setup do
    @owner = create_user!("restorer")
    @library = create_library!(name: "Restores", owner: @owner)

    travel_to(2.days.ago) do
      @plans = create_folder!(library: @library, name: "Plans")
      @drafts = create_folder!(library: @library, parent: @plans, name: "Drafts")
      @kept = note!("Kept.md", "Kept, as it was.")
      @gone = note!("Gone.md", "Gone, as it was.")
      @deep = note!("Deep.md", "Deep, as it was.", folder: @drafts)
      @still = note!("Still.md", "Never touched.")
    end
    @yesterday = 1.day.ago

    NoteManager.update!(item_id: @kept.id, user: @owner, body: "Kept, rewritten today.")
    NoteManager.update!(item_id: @deep.id, user: @owner, body: "Deep, rewritten today.")
    NoteManager.archive!(item_id: @gone.id, user: @owner)
    @new = note!("New.md", "Made today.")
    @fresh = create_folder!(library: @library, parent: @plans, name: "Fresh")
    @fresh_note = note!("Fresh.md", "Made today, in a folder made today.", folder: @fresh)
  end

  def note!(name, body, folder: @plans) = create_note!(library: @library, folder: folder, name: name, body: body, user: @owner).item

  def body_of(item) = item.reload.current_payload["body"]

  def restore(at: @yesterday, user: @owner, folder: @plans) = FolderRestorer.call(folder: folder, at: at, user: user)

  def plan(at: @yesterday, user: @owner, folder: @plans) = FolderRestorer.plan(folder: folder, at: at, user: user)

  test "the plan says what a restore would do, and changes nothing" do
    preview = assert_no_difference [-> { ContentVersion.count }, -> { ContentItem.active.count }, -> { Folder.active.count }] do
      plan
    end

    assert_equal [@deep.id, @kept.id].sort, preview.rewrites.map { it.item.id }.sort
    assert_equal [[2, 1], [2, 1]], preview.rewrites.map { [it.from.version_number, it.to.version_number] }
    assert_equal [[@gone.id, "Gone.md"]], preview.returning_items.map { [it.record.id, it.name] }
    assert_equal [@new.id], preview.archived_items.map(&:id) - [@fresh_note.id]
    assert_includes preview.archived_items.map(&:id), @fresh_note.id
    assert_equal [@fresh.id], preview.archived_folders.map(&:id)
    assert_empty preview.returning_folders
    refute preview.empty?
    assert_equal "Kept, rewritten today.\n", body_of(@kept)
  end

  test "the folder matches what it held then" do
    restore

    assert_equal ["Kept, as it was.\n", "Deep, as it was.\n", "Gone, as it was.\n", "Never touched.\n"],
      [@kept, @deep, @gone, @still].map { body_of(it) }
    assert_equal %w[Gone.md Kept.md Still.md], @plans.content_items.active.order(:name).pluck(:name)
    assert_equal %w[Drafts], @plans.children.active.pluck(:name)
    assert_equal %w[Deep.md], @drafts.content_items.active.pluck(:name)
  end

  test "what was archived since comes back, and what was created since is archived" do
    restore

    refute @gone.reload.is_archived
    assert_nil @gone.archived_at
    assert NoteIndex.active.exists?(content_item_id: @gone.id)
    assert [@new, @fresh_note].all? { it.reload.is_archived }
    assert @fresh.reload.is_archived
    refute NoteIndex.active.exists?(content_item_id: @new.id)
  end

  test "each file that goes back is a new version recording the one it rolled back to" do
    restore

    version = @kept.reload.current_version
    assert_equal [3, "rollback", 1, @owner.id], [version.version_number, version.source, version.rollback_version_number, version.user_id]
    assert_match(/\ARestored with Plans to \d+ \w+ \d{4}, \d\d:\d\d UTC\z/, version.message)
    # A file that is as it was is left alone.
    assert_equal 1, @still.reload.current_version.version_number
  end

  test "a restore is undone by another, to a moment before it" do
    travel_to(1.minute.from_now) { restore }

    travel_to(2.minutes.from_now) { restore(at: 90.seconds.ago) }

    assert_equal ["Kept, rewritten today.\n", "Deep, rewritten today.\n"], [@kept, @deep].map { body_of(it) }
    refute @new.reload.is_archived
    refute @fresh.reload.is_archived
    refute @fresh_note.reload.is_archived
    assert_equal 4, @kept.reload.current_version.version_number
  end

  # A file coming back is absent now, so the preview adds it whole, at the
  # version it comes back at, even when it was changed before it was
  # archived; and it is shown where it lands, under the name it takes.
  test "the preview adds a returning file whole, where it comes back" do
    ContentItem.where(id: @gone.id).update_all(is_archived: false, archived_at: nil)
    NoteManager.update!(item_id: @gone.id, user: @owner, body: "Gone, changed before it went.")
    NoteManager.archive!(item_id: @gone.id, user: @owner)
    NoteManager.update!(item_id: @still.id, user: @owner, name: "Gone.md")

    patch = plan.patch

    assert_includes patch, "+++ b/Plans/Gone (restored).md"
    assert_includes patch, "--- /dev/null\n+++ b/Plans/Gone (restored).md"
    assert_includes patch, "+Gone, as it was."
    assert_not_includes patch, "-Gone, changed before it went."
  end

  test "the preview shows a file in a returning folder under the name the folder takes" do
    FolderManager.archive!(folder_id: @drafts.id, user: @owner)
    older = travel_to(3.days.ago) { create_folder!(library: @library, parent: @plans, name: "Older") }
    FolderManager.update!(folder_id: older.id, name: "Drafts", user: @owner)

    patch = plan.patch

    assert_includes patch, "Plans/Drafts (restored)/Deep.md"
    assert_not_includes patch, "b/Plans/Drafts/Deep.md"
  end

  test "a folder already as it was has nothing to restore" do
    restore

    again = travel_to(1.minute.from_now) { plan }

    assert again.empty?
  end

  test "a file comes back beside whatever has taken its name since" do
    NoteManager.update!(item_id: @still.id, user: @owner, name: "Gone.md")

    restored = restore

    assert_equal ["Gone (restored).md"], restored.returning_items.map(&:name)
    assert_equal "Gone (restored).md", @gone.reload.name
    assert_equal "Gone.md", @still.reload.name
    refute @gone.is_archived
  end

  test "a folder archived since comes back with what was in it" do
    FolderManager.archive!(folder_id: @drafts.id, user: @owner)

    restored = restore

    assert_equal [@drafts.id], restored.returning_folders.map { it.record.id }
    refute @drafts.reload.is_archived
    refute @deep.reload.is_archived
    assert_equal "Deep, as it was.\n", body_of(@deep)
  end

  test "what was archived before the time stays archived" do
    long_gone = travel_to(36.hours.ago) do
      note!("Long gone.md", "Archived before.").tap { NoteManager.archive!(item_id: it.id, user: @owner) }
    end

    restore

    assert long_gone.reload.is_archived
  end

  test "a row archived with no recorded moment stays archived" do
    @gone.update_columns(archived_at: nil)

    restored = restore

    assert_empty restored.returning_items
    assert @gone.reload.is_archived
  end

  test "a file moved or renamed since is restored where it is, under the name it has" do
    NoteManager.move_to_folder!(item_id: @kept.id, folder: @drafts, user: @owner)
    NoteManager.update!(item_id: @kept.id, user: @owner, name: "Renamed.md")

    restore

    assert_equal ["Plans/Drafts/Renamed.md", "Kept, as it was.\n"], [@kept.reload.path, body_of(@kept)]
  end

  test "a skill restores with its files and records the state it is left in" do
    skill = nil
    manifest = nil
    travel_to(2.days.ago) do
      skill = create_skill!(library: @library, parent: @plans, name: "tide-tables", body: "Read the table.", user: @owner)
      manifest = skill.content_items.find_by!(name: SkillMd::FILENAME)
      SkillVersioner.record!(skill, source: "editor", user: @owner)
    end
    SkillManager.update!(skill_id: skill.id, body: "Read the table twice.", user: @owner)
    SkillFileManager.add_file!(skill_id: skill.id, directory: "", filename: "notes.txt", body: "Added today.", user: @owner)
    SkillVersioner.record!(skill.reload, source: "editor", user: @owner)

    restore

    assert_includes manifest.reload.current_payload["body"], "Read the table."
    refute_includes manifest.current_payload["body"], "twice"
    assert skill.content_items.find_by!(name: "notes.txt").is_archived
    head = skill.reload.current_skill_version
    assert_equal "rollback", head.source
    assert_equal %w[SKILL.md], head.paths
  end

  test "a mirror is refused, and one below the folder is left as it is and named" do
    mirror = create_folder!(library: @library, parent: @plans, name: "upstream")
    mirrored = note!("Readme.md", "From the repository.", folder: mirror)
    mirror.build_or_find_git_source.update!(source: "github", source_url: "https://github.com/example/upstream")

    assert_raises(MirrorReadOnly::Error) { restore(folder: mirror.reload) }

    restored = restore
    assert_equal [mirror.id], restored.skipped_mirrors.map(&:id)
    refute mirrored.reload.is_archived
    refute mirror.reload.is_archived
  end

  test "a folder made since that holds a mirror stays, with the mirror in it" do
    vendor = create_folder!(library: @library, parent: @plans, name: "Vendor")
    mirror = create_folder!(library: @library, parent: vendor, name: "upstream")
    mirrored = note!("Readme.md", "From the repository.", folder: mirror)
    mirror.build_or_find_git_source.update!(source: "github", source_url: "https://github.com/example/upstream")

    restored = restore

    assert_equal [mirror.id], restored.skipped_mirrors.map(&:id)
    assert_equal [@fresh.id], restored.archived_folders.map(&:id)
    refute vendor.reload.is_archived
    refute mirror.reload.is_archived
    refute mirrored.reload.is_archived
  end

  test "a folder that comes back beside the one that took its name leaves that one's paths alone" do
    original = replacement = inner = theirs = nil
    travel_to(2.days.ago) do
      original = create_folder!(library: @library, parent: @plans, name: "Notes")
      create_folder!(library: @library, parent: original, name: "Inner")
      replacement = create_folder!(library: @library, name: "Notes")
      inner = create_folder!(library: @library, parent: replacement, name: "Inner")
      theirs = note!("Theirs.md", "In the replacement.", folder: inner)
    end
    FolderManager.archive!(folder_id: original.id, user: @owner)
    FolderManager.move_to_folder!(folder_id: replacement.id, folder: @plans, user: @owner)

    restore

    assert_equal "Plans/Notes (restored)", original.reload.path
    assert_equal "Plans/Notes (restored)/Inner", original.children.sole.path
    assert_equal "Plans/Notes/Inner", inner.reload.path
    assert_equal "Plans/Notes/Inner/Theirs.md", theirs.reload.index.path
  end

  test "a skill's file and directory removed in the skill come back with their versions" do
    skill = nil
    travel_to(2.days.ago) do
      skill = create_skill!(library: @library, parent: @plans, name: "tide-tables", body: "Read the table.", user: @owner)
      SkillFileManager.add_file!(skill_id: skill.id, directory: "references/", filename: "table.yml", body: "high: 4", user: @owner)
      SkillFileManager.add_file!(skill_id: skill.id, directory: "examples/deep/", filename: "one.md", body: "An example.", user: @owner)
    end
    SkillFileManager.delete_file!(skill_id: skill.id, file_path: "references/table.yml", user: @owner)
    SkillFileManager.delete_directory!(skill_id: skill.id, directory: "examples/", user: @owner)
    assert_equal %w[SKILL.md], Skill.facade_from(skill.reload).files.keys

    restore

    files = Skill.facade_from(skill.reload).files
    assert_equal %w[SKILL.md examples/deep/one.md references/table.yml], files.keys.sort
    assert_equal "high: 4", files["references/table.yml"].to_s.strip
  end

  test "a restore confirmed from a plan is refused once the folder would be restored differently" do
    shown = plan.fingerprint
    assert_equal shown, plan.fingerprint, "the same plan reads the same"
    later = note!("Later.md", "Made after the preview.")

    error = assert_raises(FolderRestorer::Changed) { FolderRestorer.call(folder: @plans, at: @yesterday, user: @owner, confirming: shown) }

    assert_match(/has changed since this preview/, error.message)
    refute later.reload.is_archived
    assert @gone.reload.is_archived
    assert_equal "Kept, rewritten today.\n", body_of(@kept)

    FolderRestorer.call(folder: @plans, at: @yesterday, user: @owner, confirming: plan.fingerprint)
    assert later.reload.is_archived
  end

  # Nothing is held while the plan is built, so each write is held to the
  # version the plan read: a file written to in between stops the restore.
  test "a version written to a file after the plan was built stops the restore" do
    restorer = FolderRestorer.new(folder: @plans, at: @yesterday, user: @owner)
    kept = @kept
    owner = @owner
    restorer.define_singleton_method(:build_plan) do
      super().tap { NoteManager.update!(item_id: kept.id, user: owner, body: "Written after the preview.") }
    end

    assert_raises(FolderRestorer::Changed) { restorer.call }

    # The write stood in for another writer's inside the restore's own
    # transaction, so it went with it: what matters is that nothing was
    # rolled back to yesterday's.
    assert_equal "Kept, rewritten today.\n", body_of(@kept)
    refute @new.reload.is_archived
  end

  # Each row is found where the plan found it before it is written: a file
  # that left the folder in between is not archived where it went.
  test "a file moved out of the folder after the plan was built stops the restore" do
    elsewhere = create_folder!(library: @library, name: "Elsewhere")
    restorer = FolderRestorer.new(folder: @plans, at: @yesterday, user: @owner)
    moved = @new
    restorer.define_singleton_method(:build_plan) do
      super().tap { ContentItem.where(id: moved.id).update_all(folder_id: elsewhere.id) }
    end

    assert_raises(FolderRestorer::Changed) { restorer.call }

    refute moved.reload.is_archived
    assert_equal "Kept, rewritten today.\n", body_of(@kept)
  end

  # What is under a folder that goes is archived by name, from the plan: a
  # file that arrived in it after the plan was built is not taken with it.
  test "a file moved into a folder the restore archives stops the restore" do
    restorer = FolderRestorer.new(folder: @plans, at: @yesterday, user: @owner)
    still = @still
    fresh = @fresh
    restorer.define_singleton_method(:build_plan) do
      super().tap { ContentItem.where(id: still.id).update_all(folder_id: fresh.id) }
    end

    assert_raises(FolderRestorer::Changed) { restorer.call }

    refute @still.reload.is_archived
    refute @fresh.reload.is_archived
  end

  # A file the plan leaves as it is takes no part in the restore: a write to
  # it while the restore runs is kept, and nothing is refused.
  test "a version written to a file the plan leaves alone is kept" do
    restorer = FolderRestorer.new(folder: @plans, at: @yesterday, user: @owner)
    still = @still
    owner = @owner
    restorer.define_singleton_method(:build_plan) do
      super().tap { NoteManager.update!(item_id: still.id, user: owner, body: "Written after the preview.") }
    end

    restorer.call

    assert_equal "Written after the preview.\n", body_of(@still)
    assert_equal "Kept, as it was.\n", body_of(@kept)
  end

  # The restored skill's own name went to another skill, which stays: it
  # comes back beside that one, and its SKILL.md says the name it now has.
  test "a skill that comes back under another name says that name in its manifest" do
    research = nil
    inquiry = nil
    travel_to(2.days.ago) do
      research = create_skill!(library: @library, parent: @plans, name: "research", body: "Look it up.", user: @owner)
      inquiry = create_skill!(library: @library, parent: @plans, name: "inquiry", body: "Ask around.", user: @owner)
    end
    SkillManager.archive!(skill_id: research.id, user: @owner)
    SkillManager.update!(skill_id: inquiry.id, name: "research", user: @owner)

    restore

    assert_equal %w[research research-restored], [inquiry.reload.name, research.reload.name]
    returned = Skill.facade_from(research)
    assert_equal "research-restored", returned.frontmatter["name"]
    assert_includes returned.body, "Look it up."
    # A rename is not undone, and the manifest written back to before it
    # does not take the old name with it.
    kept = Skill.facade_from(inquiry)
    assert_equal "research", kept.frontmatter["name"]
    assert_includes kept.body, "Ask around."
  end

  test "a time that is not in the past, or from before the folder, is refused" do
    assert_raises(FolderRestorer::Error) { plan(at: 1.hour.from_now) }
    assert_raises(FolderRestorer::Error) { plan(at: nil) }
    error = assert_raises(FolderRestorer::Error) { plan(at: 3.days.ago) }
    assert_match(/created after that time/, error.message)
  end

  test "a viewer and an editor are refused, for the plan and the restore alike" do
    %w[viewer editor].each do |role|
      person = create_user!(role)
      add_member!(@library, person, role: role)

      assert_raises(RoleGuard::Refused) { plan(user: person) }
      assert_raises(RoleGuard::Refused) { restore(user: person) }
    end
    assert_equal "Kept, rewritten today.\n", body_of(@kept)
    assert @gone.reload.is_archived
  end

  test "a member restores, and so does a custom member granted the member role on the folder" do
    member = create_user!("member")
    add_member!(@library, member, role: "member")
    restore(user: member)
    assert_equal member.id, @kept.reload.current_version.user_id

    granted = create_user!("granted")
    grant!(granted, @plans, role: "member")
    travel_to(1.minute.from_now) { restore(user: granted, at: 30.seconds.ago) }
    assert_equal "Kept, as it was.\n", body_of(@kept)
  end

  test "a custom member is refused a folder outside their grant" do
    granted = create_user!("granted")
    grant!(granted, @drafts, role: "member")

    assert_raises(RoleGuard::Refused) { restore(user: granted) }
    assert_equal "Deep, rewritten today.\n", body_of(@deep)
  end

  test "someone with no membership of the library is refused" do
    stranger = create_user!("stranger")

    assert_raises(RoleGuard::Refused) { restore(user: stranger) }
  end

  test "a restore that fails part way leaves the folder as it was" do
    failing = ->(**) { raise ContentItemRestorer::RollbackError, "no" }

    ContentItemRestorer.stub(:call, failing) do
      assert_raises(ContentItemRestorer::RollbackError) { restore }
    end

    assert @gone.reload.is_archived
    refute @new.reload.is_archived
    refute @fresh.reload.is_archived
    assert_equal "Kept, rewritten today.\n", body_of(@kept)
  end
end
