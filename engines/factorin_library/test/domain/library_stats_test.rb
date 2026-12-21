# frozen_string_literal: true

require "test_helper"

# A library's numbers worth posting, counted from what is in it now.
class LibraryStatsTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Stats", owner: @owner)
  end

  def values = LibraryStats.for(@library).stats.to_h { [it.key, it.value] }

  test "files, folders, links, the share linked, skills and the most links into one file" do
    field = create_folder!(library: @library, name: "Field")
    create_folder!(library: @library, parent: field, name: "Night")
    create_skill!(library: @library, name: "press-flowers")
    create_note!(library: @library, folder: field, name: "Moths.md", body: "[[Ferns]]")
    create_note!(library: @library, folder: field, name: "Ferns.md", body: "Alone.")
    create_note!(library: @library, folder: field, name: "Lichen.md", body: "[[Ferns]] and [[Nowhere]]")

    assert_equal({files: 4, folders: 2, links: 2, linked: "75%", skills: 1, most_linked: 2}, values)
  end

  test "a folder inside a skill and an archived file are not counted" do
    skill = create_skill!(library: @library, name: "press-flowers")
    create_folder!(library: @library, parent: skill, name: "references")
    gone = create_note!(library: @library, name: "Gone.md")
    NoteManager.archive!(item_id: gone.item.id, user: @owner)

    assert_equal 0, values[:folders]
    assert_equal 1, values[:files]
  end

  test "an empty library counts zeroes and leaves out what has nothing to say" do
    assert_equal({files: 0, folders: 0, links: 0}, values)
  end

  test "the plate carries folders, files and links, each number before its word" do
    create_note!(library: @library, name: "Only.md")

    stats = LibraryStats.for(@library).plate_stats
    assert_equal %i[folders files links], stats.map(&:key)
    assert_equal ["folders", "file", "links"], stats.map(&:label)
  end
end
