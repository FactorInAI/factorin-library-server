# frozen_string_literal: true

require "test_helper"

# What one person sees where, inside one library. Three sets: readable,
# passage (derived, never granted) and the writable roots.
class VisibleLibraryTest < ActiveSupport::TestCase
  setup do
    @member = create_user!("owner")
    @library = create_library!(name: "Visible", owner: @member)
    @custom = create_user!("custom") # a member only where a test makes them one

    @clients = create_folder!(library: @library, name: "Clients")
    @acme = create_folder!(library: @library, parent: @clients, name: "Acme")
    @notes = create_folder!(library: @library, parent: @acme, name: "Notes")
    @deep = create_folder!(library: @library, parent: @notes, name: "Deep")
    @other = create_folder!(library: @library, parent: @acme, name: "Other")
  end

  test "a member's view is the whole library, with no passages" do
    view = VisibleLibrary.for(@member, @library)

    assert view.member?
    assert view.whole?
    assert_equal LibraryRole.new("admin"), view.role
    assert_equal @library.folders.active.count, view.readable_folders.count
    assert_empty view.passage_folders
    assert_nil view.readable_folder_ids
    assert view.readable?(@other)
    refute view.passage?(@clients)
    assert_nil view.writable_root_ids
    assert view.writes_somewhere?
  end

  test "a custom member reads the granted subtree, and its ancestors are passages" do
    grant!(@custom, @notes)
    view = VisibleLibrary.for(@custom, @library)

    assert view.member?, "a custom member is a member"
    refute view.whole?
    assert_equal LibraryRole.new("custom"), view.role
    assert_equal [@notes, @deep].map(&:id).to_set, view.readable_folder_ids
    assert_equal [@clients, @acme].map(&:id).to_set, view.passage_folder_ids
    assert view.readable?(@deep)
    assert view.passage?(@acme)
    refute view.passage?(@other), "a sibling of the granted folder is not on the way to it"
    refute view.readable?(@other)
    assert_equal (view.readable_folder_ids | view.passage_folder_ids), view.visible_folders.pluck(:id).to_set
    assert_equal [], view.writable_root_ids
    refute view.writes_somewhere?
  end

  # No grant writes an ancestor rule: the passages are the readable set's
  # prefixes, whichever grants contributed the readable folders.
  test "passages are derived from every grant alike" do
    grant!(@custom, @deep)
    elsewhere = create_folder!(library: @library, name: "Elsewhere")
    shared = create_folder!(library: @library, parent: elsewhere, name: "Shared")
    drafts = create_folder!(library: @library, parent: shared, name: "Drafts")
    grant!(@custom, shared, role: "editor")
    view = VisibleLibrary.for(@custom, @library)

    assert_equal [@deep, shared, drafts].map(&:id).to_set, view.readable_folder_ids
    assert_equal [@clients, @acme, @notes, elsewhere].map(&:id).to_set, view.passage_folder_ids
    assert_equal [shared.id], view.writable_root_ids
    assert view.writes_somewhere?
  end

  test "a granted folder at the library root has no passage" do
    grant!(@custom, @clients)
    view = VisibleLibrary.for(@custom, @library)

    assert_empty view.passage_folder_ids
    assert_includes view.readable_folder_ids, @other.id
  end

  test "a passage is never readable, and a readable folder is never a passage" do
    grant!(@custom, @notes)
    grant!(@custom, @other)
    view = VisibleLibrary.for(@custom, @library)

    assert_empty view.readable_folder_ids & view.passage_folder_ids
    assert_equal [@clients, @acme].map(&:id).to_set, view.passage_folder_ids
  end

  test "a grant inside a granted folder adds no passage" do
    grant!(@custom, @acme)
    grant!(@custom, @deep, role: "editor")
    view = VisibleLibrary.for(@custom, @library)

    assert_equal [@acme, @notes, @deep, @other].map(&:id).to_set, view.readable_folder_ids
    assert_equal [@clients.id].to_set, view.passage_folder_ids
    assert_equal [@deep.id], view.writable_root_ids
  end

  test "content items are the readable folders' and never a passage's" do
    grant!(@custom, @notes)
    inside = ContentItem.create!(library: @library, folder: @notes, kind: "note", name: "shared.md")
    above = ContentItem.create!(library: @library, folder: @acme, kind: "note", name: "private.md")
    root = ContentItem.create!(library: @library, folder: nil, kind: "note", name: "loose.md")
    view = VisibleLibrary.for(@custom, @library)

    assert_includes view.content_items, inside
    refute_includes view.content_items, above
    refute_includes view.content_items, root
    assert_includes VisibleLibrary.for(@member, @library).content_items, root
  end

  test "writable folders are what a picker offers: the library, or the folders a grant writes in" do
    grant!(@custom, @notes)
    grant!(@custom, @other, role: "editor")
    under = create_folder!(library: @library, parent: @other, name: "Drafts")

    member_paths = VisibleLibrary.for(@member, @library).writable_folders.map(&:path)
    assert_includes member_paths, @other.path
    assert_includes member_paths, @clients.path

    assert_equal [@other.path, under.path], VisibleLibrary.for(@custom, @library).writable_folders.map(&:path)
  end

  # Whole, so nothing is a passage; the write half still comes from the grant.
  test "a viewer with an editor grant sees the whole library and writes in the granted folder" do
    grant!(@custom, @notes, role: "editor", library_role: "viewer")
    view = VisibleLibrary.for(@custom, @library)

    assert view.whole?
    assert_empty view.passage_folders
    assert view.readable?(@other)
    assert_equal [@notes.id], view.writable_root_ids
    assert view.writes_somewhere?
    assert_equal [@notes.path, @deep.path], view.writable_folders.map(&:path)
  end

  test "a plain viewer writes nowhere, and nobody does on a lapsed plan" do
    add_member!(@library, @custom, role: "viewer")
    refute VisibleLibrary.for(@custom, @library).writes_somewhere?

    @library.stub(:read_only?, true) do
      refute VisibleLibrary.for(@member, @library).writes_somewhere?
    end
  end

  test "a custom member with no grant sees nothing" do
    add_member!(@library, @custom, role: "custom")
    view = VisibleLibrary.for(@custom, @library)

    assert view.member?
    refute view.whole?
    assert_empty view.readable_folders
    assert_empty view.passage_folders
    assert_empty view.visible_folders
    assert_empty view.content_items
    assert_empty view.writable_folders
  end

  test "a stranger sees nothing" do
    view = VisibleLibrary.for(create_user!("stranger"), @library)

    refute view.member?
    refute view.whole?
    assert_nil view.role
    assert_empty view.readable_folders
    assert_empty view.passage_folders
    assert_empty view.visible_folders
    assert_empty view.content_items
  end

  test "an archived ancestor is not a passage" do
    grant!(@custom, @notes)
    # A hidden branch above a grant: nothing there is drawn, passage or not.
    @clients.update_columns(is_archived: true)

    refute_includes VisibleLibrary.for(@custom, @library).passage_folder_ids, @clients.id
  end
end
