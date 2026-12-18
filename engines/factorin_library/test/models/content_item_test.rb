# frozen_string_literal: true

require "test_helper"

# Model-level validations on ContentItem itself: name format, kind
# inclusion, folder linkage, and sibling-name collisions (against both other
# content items and folders). There is no naming policy and no reserved root
# segment: a content item always belongs directly to a library and
# (optionally) a folder, and `name` is simply the filename.
#
# Run in every host on records it builds (FactorinLibrary::TestBuilders).
class ContentItemTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Content item rules", owner: @owner)
  end

  def build_item(**overrides)
    ContentItem.new({library: @library, kind: "note", name: "Notes.md"}.merge(overrides))
  end

  # What a path bar calls a thing that has no name yet — a readable name in
  # the shape the file will have, per kind, from the engine's locale.
  test "untitled_name reads as the file the kind will be" do
    assert_equal "Untitled note.md", ContentItem.untitled_name("note")
    assert_equal "Untitled prompt.md", ContentItem.untitled_name("prompt")
    assert_equal "Untitled attachment", ContentItem.untitled_name("attachment")
    assert_equal "untitled-skill", ContentItem.untitled_name("skill")
  end

  test "kind_label reads the kind's word from the engine's locale" do
    assert_equal "Note", ContentItem.kind_label("note")
    assert_equal "Attachments", ContentItem.kind_label("attachment", plural: true)
  end

  # ── kind ────────────────────────────────────────────────────────────────

  test "kind must be present" do
    item = build_item(kind: nil)
    assert_not item.valid?
    assert_includes item.errors[:kind], "can't be blank"
  end

  test "kind must be one of the configured kinds" do
    # "skill" is not a ContentItem kind — a skill is a Folder (see Folder,
    # Skill) — so it is rejected here just like any other unknown kind.
    item = build_item(kind: "skill")
    assert_not item.valid?
    assert_includes item.errors[:kind], "is not included in the list"
  end

  # ── name ────────────────────────────────────────────────────────────────

  test "name must be present" do
    item = build_item(name: "")
    assert_not item.valid?
    assert_includes item.errors[:name], "can't be blank"
  end

  test "name may not contain a path separator or colon" do
    ["notes/filed.md", "notes\\filed.md", "notes:filed.md"].each do |name|
      item = build_item(name: name)
      assert_not item.valid?, "#{name.inspect} was accepted"
      assert_includes item.errors[:name].first, "may not contain"
    end
  end

  test "name may not start with a dot" do
    item = build_item(name: ".hidden.md")
    assert_not item.valid?
    assert_includes item.errors[:name].first, "'.'"
  end

  # ── folder linkage ─────────────────────────────────────────────────────

  test "a folder from a different library is rejected" do
    other = create_library!(name: "Content item elsewhere", owner: @owner)
    foreign_folder = create_folder!(library: other, name: "Foreign")
    item = build_item(folder: foreign_folder)
    assert_not item.valid?
    assert_includes item.errors[:folder].first, "same library"
  end

  test "a folder from the same library is accepted" do
    folder = create_folder!(library: @library, name: "Notes Folder")
    assert build_item(name: "Filed.md", folder: folder).valid?
  end

  test "no folder means the library's library root" do
    assert_nil build_item.folder
    assert build_item.valid?
  end

  # ── sibling name collisions ────────────────────────────────────────────

  test "name must be unique among sibling content items at the library root" do
    build_item(name: "Duplicate.md").save!
    dup = build_item(name: "Duplicate.md")
    assert_not dup.valid?
    assert_includes dup.errors[:name].first, "already taken by a file"
  end

  test "the sibling name check is case-insensitive" do
    build_item(name: "Duplicate.md").save!
    dup = build_item(name: "DUPLICATE.MD")
    assert_not dup.valid?
    assert_includes dup.errors[:name].first, "already taken by a file"
  end

  test "name must be unique among sibling content items within a folder" do
    folder = create_folder!(library: @library, name: "Shared Folder")
    build_item(name: "Duplicate.md", folder: folder).save!
    dup = build_item(name: "Duplicate.md", folder: folder)
    assert_not dup.valid?
    assert_includes dup.errors[:name].first, "already taken by a file"
  end

  test "the same name is free in a different folder" do
    folder_a = create_folder!(library: @library, name: "Folder A")
    folder_b = create_folder!(library: @library, name: "Folder B")
    build_item(name: "Same.md", folder: folder_a).save!

    assert build_item(name: "Same.md", folder: folder_b).valid?
  end

  # ── Markdown is a note, everywhere ──────────────────────────────────────

  test "a markdown file cannot be an attachment, whatever asks" do
    item = build_item(name: "Plan.md", kind: "attachment")

    refute item.valid?
    assert_includes item.errors[:kind].first, "markdown is a note"
  end

  test "the rule follows the extension, not the kind it was asked for" do
    refute build_item(name: "a.markdown", kind: "attachment").valid?
    assert build_item(name: "a.py", kind: "attachment").valid?
    assert build_item(name: "a.png", kind: "attachment").valid?
  end

  # ── The extension is the app's job ──────────────────────────────────────

  # A note is a markdown file. Nobody should have to type ".md", and nobody
  # should be able to leave it off — `name` is the filename wherever a host
  # writes the item out, and a note without .md is not a note to any markdown
  # tool.
  test "a note and a prompt get .md whether or not it was typed" do
    assert_equal "Meeting notes.md", build_item(name: "Meeting notes").tap(&:valid?).name
    assert_equal "Weekly review.md", build_item(name: "Weekly review", kind: "prompt").tap(&:valid?).name
  end

  test "a name that already ends in .md is left alone, in any case" do
    assert_equal "Notes.md", build_item(name: "Notes.md").tap(&:valid?).name
    assert_equal "README.MD", build_item(name: "README.MD").tap(&:valid?).name
  end

  # A skill's support files are content items of kind "note" whatever they
  # actually are — scripts/analyze.py is stored that way — so a name
  # that already carries an extension keeps exactly the one it has.
  test "a name with some other extension is not renamed" do
    assert_equal "analyze.py", build_item(name: "analyze.py").tap(&:valid?).name
    assert_equal "example.yml", build_item(name: "example.yml").tap(&:valid?).name
  end

  # An attachment's extension is whatever its bytes are; the app has no opinion.
  test "an attachment keeps the name it was given" do
    assert_equal "diagram", build_item(name: "diagram", kind: "attachment").tap(&:valid?).name
    assert_equal "diagram.png", build_item(name: "diagram.png", kind: "attachment").tap(&:valid?).name
  end

  test "surrounding whitespace is not part of a name" do
    assert_equal "Meeting notes.md", build_item(name: "  Meeting notes  ").tap(&:valid?).name
  end

  # Runs before validation, so uniqueness is checked against the stored name
  # rather than the typed one.
  test "the stored name is what uniqueness is judged on" do
    ContentItem.create!(library: @library, kind: "note", name: "Duplicate.md")

    assert_not build_item(name: "Duplicate").valid?,
      "\"Duplicate\" becomes Duplicate.md, which is taken"
  end

  # The form needs the answer before the row exists, so the rule has one
  # implementation and both callers use it.
  test "filename_for answers the same question without a row" do
    assert_equal "Untitled.md", ContentItem.filename_for("note", "Untitled")
    assert_equal "analyze.py", ContentItem.filename_for("note", "analyze.py")
    assert_equal "diagram", ContentItem.filename_for("attachment", "diagram")
  end

  # An attachment, because a note named "Shared" becomes "Shared.md" and does
  # not collide — so the sibling namespace has to be tested with a kind that
  # keeps the name it was given.
  test "a content item may not share a name with a sibling folder" do
    create_folder!(library: @library, name: "Shared")
    item = build_item(name: "Shared", kind: "attachment")
    assert_not item.valid?
    assert_includes item.errors[:name].first, "already taken by a folder"
  end

  # ── When it was archived ─────────────────────────────────────────────────

  test "archiving stamps the moment, and coming back clears it" do
    item = create_note!(library: @library, name: "Stamped.md", user: @owner).item
    assert_nil item.archived_at

    freeze_time do
      NoteManager.archive!(item_id: item.id, user: @owner)
      assert_equal Time.current, item.reload.archived_at
    end

    item.update!(is_archived: false)
    assert_nil item.reload.archived_at
  end

  test "archiving a folder stamps what was live in it, and leaves what was already archived its own moment" do
    folder = create_folder!(library: @library, name: "Stamped")
    live = create_note!(library: @library, folder: folder, name: "Live.md", user: @owner).item
    earlier = create_note!(library: @library, folder: folder, name: "Earlier.md", user: @owner).item
    travel_to(2.days.ago) { NoteManager.archive!(item_id: earlier.id, user: @owner) }
    archived_earlier = earlier.reload.archived_at

    FolderManager.archive!(folder_id: folder.id, user: @owner)

    assert_equal folder.reload.archived_at, live.reload.archived_at
    assert live.is_archived
    assert_equal archived_earlier, earlier.reload.archived_at
  end

  # ── A free name beside a taken one ───────────────────────────────────────

  test "sibling_name marks the name with a word, before its extension, and counts up while taken" do
    folder = create_folder!(library: @library, name: "Siblings")
    naming = {library: @library, folder_id: folder.id, name: "Tides.md", label: "restored"}

    assert_equal "Tides (restored).md", ContentItem.sibling_name(**naming)

    create_note!(library: @library, folder: folder, name: "Tides (restored).md", user: @owner)
    assert_equal "Tides (restored 2).md", ContentItem.sibling_name(**naming)

    create_folder!(library: @library, parent: folder, name: "Tides (Restored 2).md")
    assert_equal "Tides (restored 3).md", ContentItem.sibling_name(**naming)
  end

  test "sibling_name drops what a name may not hold, and hyphenates for a skill's file" do
    naming = {library: @library, folder_id: nil, name: "notes.yml"}

    assert_equal "notes (AdaB's copy).yml", ContentItem.sibling_name(**naming, label: "Ada/B's: copy")
    assert_equal "notes-copy.yml", ContentItem.sibling_name(**naming, label: "copy", hyphenated: true)
  end
end
