# frozen_string_literal: true

require "test_helper"

# A library record as a row of Ui::ResourceListComponent. The core's row
# carries the record's last edit and Read-only, and no badges of its own; a
# host adds its own through the :library_index_rows load hook.
class LibraryIndexRowsTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Rows Orchard", owner: @owner)
    @folder = create_folder!(library: @library, name: "Recipes")
    @rows = LibraryIndexRows.new(library: @library)
  end

  test "a row is filled from the record and the caller's title, path and words" do
    row = @rows.row(@folder, title: "Recipes", path: "/rows-orchard/Recipes", emblem: :mark, description: "Dinners")

    assert_equal "Recipes", row[:title]
    assert_equal "/rows-orchard/Recipes", row[:path]
    assert_equal :mark, row[:emblem]
    assert_equal "Dinners", row[:description]
    assert_equal @folder.updated_at, row[:updated_at]
    assert_equal false, row[:read_only]
  end

  test "an ordinary record's row has no badges" do
    assert_equal [], @rows.row(@folder, title: "Recipes", path: "/x")[:badges]
  end
end
