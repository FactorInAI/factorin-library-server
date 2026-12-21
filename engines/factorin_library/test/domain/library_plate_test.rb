# frozen_string_literal: true

require "test_helper"

# A library drawn as one picture, the growth wheel: folders at the root as
# slices, years as rings, files as dots, links through the middle.
class LibraryPlateTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Plates", owner: @owner)
    @moths = create_folder!(library: @library, name: "moths")
    @deep = create_folder!(library: @library, parent: @moths, name: "deep")
    @ferns = create_folder!(library: @library, name: "Ferns")
  end

  def layout(names: false) = LibraryPlate.for(@library).layout(names: names)

  test "each folder at the root is a slice holding everything under it, the weightiest first" do
    create_note!(library: @library, name: "Index.md")
    create_note!(library: @library, folder: @deep, name: "Night.md")
    create_note!(library: @library, folder: @moths, name: "Day.md")
    create_note!(library: @library, folder: @ferns, name: "Bracken.md")
    create_skill!(library: @library, name: "press-flowers", parent: @ferns)

    slices = layout.slices
    assert_equal ["moths", "Top level", "Ferns", "Skills"], slices.map(&:name), "equal slices keep their order"
    assert_equal [2, 1, 1, 1], slices.map(&:count), "a skill's files are the skills' slice, wherever it sits"
    assert(slices.each_cons(2).all? { |a, b| a.finish < b.start }, "slices go round in order without overlapping")
  end

  test "a slice with no files is left out" do
    create_note!(library: @library, folder: @ferns, name: "Bracken.md")

    assert_equal ["Ferns"], layout.slices.map(&:name)
  end

  test "years written are rings, oldest inside, and a file sits in its year" do
    create_note!(library: @library, folder: @ferns, name: "Old.md", body: "---\ncreated: 2019-05-01\n---\nOld.")
    create_note!(library: @library, folder: @ferns, name: "New.md")

    rings = layout.rings
    assert_equal [2019, Date.current.year], rings.map(&:year)
    assert_operator rings.first.outer, :<=, rings.last.inner
    assert_equal [0, 1], layout.dots.map(&:ring).sort
  end

  test "links are drawn once a pair, a link to a skill to its SKILL.md, and none to an archived file" do
    create_skill!(library: @library, name: "press-flowers")
    create_note!(library: @library, folder: @ferns, name: "A.md", body: "[[B]] and [press](/press-flowers/SKILL.md)")
    create_note!(library: @library, folder: @ferns, name: "B.md", body: "[[A]]")
    gone = create_note!(library: @library, folder: @ferns, name: "C.md", body: "[[A]]")
    NoteManager.archive!(item_id: gone.item.id, user: @owner)

    links = layout.plate_links
    assert_equal 2, links.size
    skills = layout.slices.index { it.key == "skills" }
    assert(links.any? { [it.from, it.to].include?(skills) }, "the link to the skill lands in the skills' slice")
    assert_equal 3, layout.dots.size
  end

  test "names stand at the rim only when asked for, and name folders and nothing deeper" do
    create_note!(library: @library, folder: @deep, name: "Secret plan.md")

    assert_nil layout.slices.first.label
    named = layout(names: true)
    assert_equal "moths", named.slices.first.label.text
    assert_not_includes named.as_json.to_json, "Secret plan"
    assert_not_includes named.as_json.to_json, "deep"
  end

  test "the same library draws the same plate" do
    3.times { create_note!(library: @library, folder: @ferns, name: "N#{it}.md", body: "[[N#{(it + 1) % 3}]]") }

    assert_equal LibraryPlate.for(@library).as_json, LibraryPlate.for(@library).as_json
  end

  test "an empty library draws an empty wheel" do
    json = LibraryPlate.for(@library).as_json

    assert_equal [], json[:plain][:slices]
    assert_equal [], json[:plain][:dots]
  end

  test "a plate is numbered by the library's age in days, its first day 1" do
    plate = LibraryPlate.for(@library)
    made = @library.created_at.to_date
    assert_equal 1, plate.number(today: made)
    assert_equal 31, plate.number(today: made + 30)
  end

  test "each slice's color is its own, at one lightness, in both themes" do
    4.times { create_note!(library: @library, folder: create_folder!(library: @library, name: "F#{it}"), name: "N.md") }

    colors = layout.slices.map(&:light)
    assert_equal colors.uniq, colors
    assert(colors.all? { it.match?(/\A#\h{6}\z/) })
    assert_not_equal colors, layout.slices.map(&:dark)
  end

  # Each slice is at least MIN_SLICE wide, so past MAX_SLICES the smallest
  # root folders share the last one rather than run past the turn.
  test "a library with more root folders than the wheel holds folds the smallest into one slice" do
    groups = 150.times.map { |i| {key: i, name: "F#{i}", ids: Array.new(1 + i % 7) { |n| "#{i}-#{n}" }} }
    files = groups.flat_map { it[:ids] }.to_h { [it, {year: 2024, attachment: false, links: 0}] }
    layout = LibraryPlate::Layout.new(groups: groups, files: files, links: [], rest_name: "Other folders")

    slices = layout.slices
    assert_equal LibraryPlate::Layout::MAX_SLICES, slices.size
    assert_equal "Other folders", slices.last.name
    assert_equal files.size, slices.sum(&:count), "every file is in a slice"
    assert(slices.each_cons(2).all? { |a, b| a.finish < b.start }, "slices go round in order without overlapping")
    assert_operator slices.last.finish.round(6), :<=, 360 - LibraryPlate::Layout::OPENING / 2
  end

  # The top level and the skills are slices of their own however few files
  # they hold: only root folders fold, and the folded slice goes last.
  test "past the turn, the top level and the skills keep their slices" do
    folders = 150.times.map { |i| {key: i, name: "F#{i}", ids: Array.new(3) { |n| "#{i}-#{n}" }} }
    groups = [{key: :top, name: "Top level", ids: ["t"]}] + folders + [{key: :skills, name: "Skills", ids: ["s"]}]
    files = groups.flat_map { it[:ids] }.to_h { [it, {year: 2024, attachment: false, links: 0}] }
    slices = LibraryPlate::Layout.new(groups: groups, files: files, links: [], rest_name: "Other folders").slices

    assert_equal LibraryPlate::Layout::MAX_SLICES, slices.size
    assert_equal %w[top skills], slices.map { it.key.to_s } & %w[top skills]
    assert_equal "Other folders", slices.last.name
    assert_equal files.size, slices.sum(&:count)
  end

  # A file rewritten often weighs more than one written once, and a slice
  # weighs what its files do, so it goes round first and its dot is larger.
  test "a file's edits weigh it and its slice" do
    groups = [{key: :a, name: "A", ids: %w[a1 a2]}, {key: :b, name: "B", ids: %w[b1 b2]}]
    files = {
      "a1" => {year: 2024, attachment: false, links: 0, edits: 0}, "a2" => {year: 2024, attachment: false, links: 0, edits: 0},
      "b1" => {year: 2024, attachment: false, links: 0, edits: 30}, "b2" => {year: 2024, attachment: false, links: 0, edits: 0}
    }
    layout = LibraryPlate::Layout.new(groups: groups, files: files, links: [])

    assert_equal %w[B A], layout.slices.map(&:name)
    radii = layout.send(:placed_dots).transform_values(&:r)
    assert_operator radii["b1"], :>, radii["b2"]
  end

  test "edits count the versions written here after the first, not those that arrived" do
    note = create_note!(library: @library, folder: @ferns, name: "Often.md")
    first = ContentVersion.find_by!(content_item_id: note.id)
    {2 => "editor", 3 => "mcp", 4 => "git"}.each do |number, source|
      first.dup.tap { it.assign_attributes(version_number: number, source: source) }.save!(validate: false)
    end

    assert_equal 2, LibraryPlate.for(@library).send(:files).fetch(note.id)[:edits]
  end
end
