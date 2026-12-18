require "test_helper"

class NoteTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Note Library", owner: create_user!("owner"))
    @item = create_note!(library: @library, name: "Test Note One.md", body: "Freeform account note body.").item
  end

  test "loads a note from its content item" do
    note = Note.new(@item)
    assert_equal "Test Note One.md", note.name
    assert_equal "Freeform account note body.\n", note.body
  end

  test "exposes the underlying content item" do
    note = Note.new(@item)
    assert_kind_of ContentItem, note.item
    assert_equal "note", note.item.kind
  end

  test "library and folder accessors for a root-level library note" do
    note = Note.new(@item)
    assert_equal @library, note.library
    assert_equal @library.id, note.library_id
    assert_nil note.folder
    assert_nil note.folder_id
  end

  test "extract_index returns the index attributes" do
    note = Note.new(@item)
    idx = note.extract_index
    assert_equal @item.id, idx[:content_item_id]
    assert_equal @library.id, idx[:library_id]
    assert_equal "Test Note One.md", idx[:name]
    assert_equal "Test Note One.md", idx[:path]
  end

  test "NoteIndexer.apply! upserts a NoteIndex for the content item" do
    NoteIndex.where(content_item_id: @item.id).delete_all
    NoteIndexer.apply!(@item)
    assert NoteIndex.exists?(content_item_id: @item.id)
  end

  test "creates an library-level note through the service" do
    note = nil
    assert_difference -> { @library.content_items.where(kind: "note").count }, 1 do
      note = create_note!(library: @library, name: "New Library Note.md", body: "Body")
    end
    assert_equal @library, note.library
  end
end
