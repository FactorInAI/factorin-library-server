require "test_helper"

# NameScopes is shared by every named row a listing searches or orders; Folder
# is the smallest includer the engine has, so it stands in for all of them
# here, scoped to one library so a host's other rows never count. A host's own
# includers are tested in its own suite.
class NameScopesTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Names Library", owner: create_user!("owner"))
    @folders = @library.folders
  end

  test "search_by_name treats a wildcard as a literal" do
    exact = create_folder!(library: @library, name: "100%")
    create_folder!(library: @library, name: "100 apples")

    assert_equal [exact], @folders.search_by_name("100%").to_a
  end

  test "search_by_name is a case-insensitive substring match" do
    folder = create_folder!(library: @library, name: "Quarterly Report")

    assert_includes @folders.search_by_name("terly rep"), folder
    assert_not_includes @folders.search_by_name("weekly"), folder
  end

  test "search_by_name with a blank query returns everything" do
    create_folder!(library: @library, name: "Anything")

    assert_equal @folders.count, @folders.search_by_name("  ").count
    assert_equal @folders.count, @folders.search_by_name(nil).count
  end

  test "alphabetical orders by name without regard to case" do
    ids = %w[banana Apple cherry].map { create_folder!(library: @library, name: it).id }

    assert_equal %w[Apple banana cherry], @folders.where(id: ids).alphabetical.pluck(:name)
  end
end
