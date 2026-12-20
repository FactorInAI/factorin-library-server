# frozen_string_literal: true

require "test_helper"

# What happened in a library as one person may see it: versions, archives,
# restores and syncs merged by time, paged without a gap or a repeat, cut to
# what they reach, and a host's own entries among them.
class LibraryActivityTest < ActiveSupport::TestCase
  include ViewComponent::TestHelpers

  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Busy Orchard", owner: @owner)
    @start = 1.day.ago.change(usec: 0)
  end

  def at(minutes, &) = travel_to(@start + minutes.minutes, &)

  def note!(name, **options) = create_note!(library: @library, name: name, user: @owner, **options).item

  def page(user: @owner, **options) = LibraryActivity.for(user, @library).page(**options)

  # Each entry as what was done and to what.
  def told(entries)
    entries.map do |entry|
      case entry
      when Activity::VersionRowComponent then [entry.verb, entry.content_item.path]
      when Activity::EventRowComponent then [entry.event.action, entry.event.subject.path]
      end
    end
  end

  test "every version is an entry, newest first" do
    plan = at(0) { note!("Plan.md") }
    at(1) { note!("Trip.md") }
    at(2) { NoteManager.update!(item_id: plan.id, user: @owner, body: "Again", source: "mcp") }

    assert_equal [["Edited", "Plan.md"], ["Created", "Trip.md"], ["Created", "Plan.md"]], told(page.entries)
    assert_nil page.older_before
  end

  test "an archive says who did it and through what, and a folder's is one entry" do
    folder = create_folder!(library: @library, name: "Plans")
    note = at(0) { note!("Trip.md", folder: folder) }
    loose = at(1) { note!("Loose.md") }
    at(2) { NoteManager.archive!(item_id: loose.id, user: @owner, source: "mcp") }
    at(3) { FolderManager.archive!(folder_id: folder.id, user: @owner, source: "editor") }

    entries = page.entries
    assert_equal [["archived", "Plans"], ["archived", "Loose.md"], ["Created", "Loose.md"], ["Created", "Plans/Trip.md"]], told(entries)
    assert_equal [[@owner, "editor"], [@owner, "mcp"]], entries.first(2).map { [it.event.user, it.event.source] }
    assert note.reload.is_archived?
  end

  # A move or a rename writes no version, so it is an event of its own, with
  # the path it had and the path it took, the folder's row alone.
  test "moves and renames are entries, with the path each had and took" do
    plans = create_folder!(library: @library, name: "Plans")
    archive = create_folder!(library: @library, name: "Archive")
    trip = at(0) { note!("Trip.md") }
    skill = at(1) { create_skill!(library: @library, name: "trip-care", user: @owner) }
    at(2) { NoteManager.update!(item_id: trip.id, user: @owner, name: "Journey.md", source: "mcp") }
    at(3) { NoteManager.move_to_folder!(item_id: trip.id, folder: plans, user: @owner, source: "editor") }
    at(4) { FolderManager.move_to_folder!(folder_id: plans.id, folder: archive, user: @owner, source: "editor") }
    at(5) { SkillManager.move_to_folder!(skill_id: skill.id, folder: archive, user: @owner, source: "mcp") }

    events = page.entries.grep(Activity::EventRowComponent).map(&:event)
    assert_equal [["moved", "trip-care", "Archive/trip-care", "mcp"], ["moved", "Plans", "Archive/Plans", "editor"],
      ["moved", "Journey.md", "Plans/Journey.md", "editor"], ["renamed", "Trip.md", "Journey.md", "mcp"]],
      events.map { [it.action, it.from_path, it.to_path, it.source] }
    assert events.all? { it.user == @owner }
  end

  test "a save that keeps the name is no rename" do
    trip = note!("Trip.md")
    NoteManager.update!(item_id: trip.id, user: @owner, name: "Trip.md", body: "Again")

    assert_empty LibraryEvent.where(action: %w[moved renamed])
  end

  # Where it came from may lie outside a grant, so a custom member reads the
  # path it has now.
  test "a move names where it came from only to a reader of the whole library" do
    shared = create_folder!(library: @library, name: "Shared")
    secret = create_folder!(library: @library, name: "Secret plans")
    note = note!("Trip.md", folder: secret)
    NoteManager.move_to_folder!(item_id: note.id, folder: shared, user: @owner)
    reader = create_user!("reader")
    grant!(reader, shared)

    whole = render_inline(page.entries.grep(Activity::EventRowComponent).first).text.squish
    granted = render_inline(page(user: reader).entries.grep(Activity::EventRowComponent).first).text.squish
    assert_includes whole, "Moved Secret plans/Trip.md to Shared/Trip.md via"
    assert_includes granted, "Moved Shared/Trip.md via"
    assert_not_includes granted, "Secret"
  end

  # Two requests that each read the folder before either archived it.
  test "a folder two people archive at once is one entry, the first one's" do
    folder = create_folder!(library: @library, name: "Plans")
    second = create_user!("second")
    add_member!(@library, second, role: "admin")
    mine, theirs = Folder.find(folder.id), Folder.find(folder.id)

    mine.archive!(user: @owner, source: "editor")
    theirs.archive!(user: second, source: "editor")

    assert_equal [@owner], LibraryEvent.where(folder: folder, action: "archived").map(&:user)
  end

  # A request that read the folder before somebody moved it out of the grant.
  test "a folder moved out of a custom member's grant is not archived by a request that read it before" do
    shared = create_folder!(library: @library, name: "Shared")
    private_folder = create_folder!(library: @library, name: "Private")
    plans = create_folder!(library: @library, parent: shared, name: "Plans")
    nested = create_folder!(library: @library, parent: plans, name: "Nested")
    note = note!("Payroll.md", folder: nested)
    member = create_user!("member")
    grant!(member, shared, role: "member")
    stale = Folder.find(plans.id)
    stale.parent
    Folder.find(plans.id).update!(parent: private_folder)

    assert_no_difference -> { LibraryEvent.count } do
      assert_raises(RoleGuard::Refused) { stale.archive!(user: member, source: "editor") }
    end
    assert_equal [false, false, false], [plans, nested, note].map { it.reload.is_archived? }
  end

  test "archiving what is already archived is no second entry" do
    note = note!("Plan.md")

    assert_difference -> { LibraryEvent.count }, 1 do
      2.times { NoteManager.archive!(item_id: note.id, user: @owner, source: "editor") }
    end
  end

  test "a refused archive leaves no entry" do
    viewer = create_user!("viewer")
    add_member!(@library, viewer, role: "viewer")
    note = note!("Plan.md")

    assert_no_difference -> { LibraryEvent.count } do
      assert_raises(RoleGuard::Refused) { NoteManager.archive!(item_id: note.id, user: viewer, source: "editor") }
    end
  end

  test "a file a folder's restore brings back is an entry" do
    folder = at(0) { create_folder!(library: @library, name: "Plans") }
    note = at(0) { note!("Trip.md", folder: folder) }
    at(10) { NoteManager.archive!(item_id: note.id, user: @owner, source: "editor") }
    at(20) { FolderRestorer.call(folder: folder, at: @start + 5.minutes, user: @owner) }

    newest = page.entries.first
    assert_equal ["restored", "Plans/Trip.md"], told([newest]).first
    assert_equal [@owner, "rollback"], [newest.event.user, newest.event.source]
  end

  # The mirror's sync row names a folder they do not reach.
  test "a member granted a folder inside a mirror sees the sync's versions of what they reach" do
    mirror = create_folder!(library: @library, name: "vendor-docs")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "main")
    guides = create_folder!(library: @library, parent: mirror, name: "guides")
    NoteManager.create!(library: @library, folder: guides, name: "Setup.md", body: "x", source: "git", from_git_sync: true)
    NoteManager.create!(library: @library, folder: mirror, name: "README.md", body: "x", source: "git", from_git_sync: true)
    LibraryEvent.record!("synced", mirror, source: "git")
    member = create_user!("member")
    grant!(member, guides)

    assert_equal [["Created", "vendor-docs/guides/Setup.md"]], told(page(user: member).entries)
    assert_equal [["synced", "vendor-docs"]], told(page.entries)
  end

  # The sync's own versions stay in each file's history.
  test "a sync is the mirror's one entry, not one for each file" do
    mirror = create_folder!(library: @library, name: "vendor-docs")
    mirror.create_git_source!(source: "github", source_url: "https://github.com/acme/docs", default_branch: "main")
    3.times do |i|
      NoteManager.create!(library: @library, folder: mirror, name: "Guide #{i}.md", body: "x", source: "git", from_git_sync: true)
    end
    LibraryEvent.record!("synced", mirror, source: "git")

    assert_equal [["synced", "vendor-docs"]], told(page.entries)
  end

  test "pages follow each other with no gap and no repeat, and the last says so" do
    7.times { |i| at(i) { note!("Note #{i}.md") } }
    at(8) { NoteManager.archive!(item_id: ContentItem.find_by!(library: @library, name: "Note 0.md").id, user: @owner, source: "editor") }

    seen = []
    before = nil
    loop do
      found = page(before: before, limit: 3)
      seen.concat(told(found.entries))
      break unless (before = found.older_before)
    end

    assert_equal [["archived", "Note 0.md"], *6.downto(0).map { ["Created", "Note #{it}.md"] }], seen
  end

  test "a page never ends between two entries of one moment" do
    at(0) { note!("Old.md") }
    at(1) { 2.times { note!("Pair #{it}.md") } }
    at(2) { note!("New.md") }

    first = page(limit: 2)
    assert_equal [["Created", "New.md"]], told(first.entries)
    assert_equal ["Pair 0.md", "Pair 1.md"], told(page(before: first.older_before, limit: 2).entries).map(&:last).sort
  end

  test "a moment with more entries than a page holds is one page, and the next starts before it" do
    at(0) { note!("Old.md") }
    at(1) { 3.times { note!("Burst #{it}.md") } }

    first = page(limit: 2)
    assert_equal ["Burst 0.md", "Burst 1.md", "Burst 2.md"], told(first.entries).map(&:last).sort
    assert_equal [["Created", "Old.md"]], told(page(before: first.older_before, limit: 2).entries)
  end

  test "a custom member's activity holds what their grants reach and nothing else" do
    shared = create_folder!(library: @library, name: "Shared")
    at(0) { note!("Private.md") }
    granted = at(1) { note!("Granted.md", folder: shared) }
    at(2) { NoteManager.archive!(item_id: note!("Secret.md").id, user: @owner, source: "editor") }
    at(3) { NoteManager.archive!(item_id: granted.id, user: @owner, source: "editor") }
    reader = create_user!("reader")
    grant!(reader, shared)

    assert_equal [["archived", "Shared/Granted.md"], ["Created", "Shared/Granted.md"]], told(page(user: reader).entries)
  end

  # An archived folder keeps its path, and a new one may take it.
  test "a grant on a folder does not reach the archived one that had its name" do
    old = create_folder!(library: @library, name: "Plans")
    at(0) { note!("Payroll.md", folder: create_folder!(library: @library, parent: old, name: "Private")) }
    at(1) { FolderManager.archive!(folder_id: old.id, user: @owner, source: "editor") }
    plans = create_folder!(library: @library, name: "Plans")
    trips = create_folder!(library: @library, parent: plans, name: "Trips")
    at(2) { note!("Lisbon.md", folder: trips) }
    at(3) { FolderManager.archive!(folder_id: trips.id, user: @owner, source: "editor") }
    reader = create_user!("reader")
    grant!(reader, plans)

    assert_equal [["archived", "Plans/Trips"], ["Created", "Plans/Trips/Lisbon.md"]], told(page(user: reader).entries)
  end

  # #extra_entries runs between the core's rows and their subjects, which is
  # where the move lands here.
  test "a file or folder moved out of a custom member's reach while the page loads is not named" do
    shared = create_folder!(library: @library, name: "Shared")
    private_folder = create_folder!(library: @library, name: "Private")
    at(0) { note!("Kept.md", folder: shared) }
    moved = at(1) { note!("Draft.md", folder: shared) }
    archived = create_folder!(library: @library, parent: shared, name: "Old")
    at(2) { FolderManager.archive!(folder_id: archived.id, user: @owner, source: "editor") }
    reader = create_user!("reader")
    grant!(reader, shared)
    activity = LibraryActivity.for(reader, @library)
    activity.define_singleton_method(:extra_entries) do |_window|
      ContentItem.find(moved.id).update!(folder: private_folder, name: "Payroll.md")
      Folder.find(archived.id).update!(parent: private_folder, name: "Payroll")
      []
    end

    assert_equal [["Created", "Shared/Kept.md"]], told(activity.page.entries)
  end

  test "another library's activity is not here" do
    other = create_library!(name: "Other Orchard", owner: @owner)
    create_note!(library: other, name: "Elsewhere.md", user: @owner)

    assert_empty told(page.entries)
  end

  # The host is asked for the stretch of time the page covers, and what it
  # answers takes its place by time.
  test "a host's entries are asked for in the page's window and fall in by time" do
    4.times { |i| at(i * 10) { note!("Note #{i}.md") } }
    entry = Struct.new(:at).new(@start + 25.minutes)
    asked = []
    activity = LibraryActivity.for(@owner, @library)
    activity.define_singleton_method(:extra_entries) do |window|
      asked << window
      [entry]
    end

    found = activity.page(limit: 2)

    assert_equal [LibraryActivity::Window.new(before: nil, after: @start + 10.minutes, limit: 3)], asked
    assert_equal entry, found.entries.last
    assert_equal entry.at, found.older_before
  end
end
