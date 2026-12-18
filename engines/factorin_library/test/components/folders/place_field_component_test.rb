# frozen_string_literal: true

require "test_helper"

# The folder picker on a content form: the library's real folders,
# path-sorted, with skill folders and their subtrees left out (a library item
# cannot live inside a skill).
class Folders::PlaceFieldComponentTest < ActiveSupport::TestCase
  setup do
    @library = create_library!(name: "Place field", owner: create_user!("placer"))
    @tasks = create_folder!(library: @library, name: "tasks")
    @open = create_folder!(library: @library, parent: @tasks, name: "open")
    create_skill!(library: @library, name: "github-search")
    analysis = create_skill!(library: @library, name: "data-analysis")
    create_folder!(library: @library, parent: analysis, name: "scripts")
    create_folder!(library: @library, parent: analysis, name: "references")
  end

  def component(value: nil)
    Folders::PlaceFieldComponent.new(form: nil, library: @library, value: value)
  end

  test "lists ordinary folders as path/id pairs" do
    options = component.folder_options

    assert_includes options, ["tasks", @tasks.id]
    assert_includes options, ["tasks/open", @open.id]
  end

  test "excludes skill folders and everything nested inside their subtree" do
    paths = component.folder_options.map(&:first)

    refute_includes paths, "github-search"
    refute_includes paths, "data-analysis"
    refute_includes paths, "data-analysis/scripts"
    refute_includes paths, "data-analysis/references"
  end

  test "selected_path resolves the option matching the given folder_id" do
    assert_equal "tasks/open", component(value: @open.id).selected_path
  end

  test "selected_path is nil when no folder is selected" do
    assert_nil component(value: nil).selected_path
  end
end

# Who is looking decides what is offered: a member whose library role does
# not write gets the folders a grant lets them write into, and not the name of
# anything else in the library.
class Folders::PlaceFieldGrantTest < ActiveSupport::TestCase
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Place grants", owner: @admin)
    @person = create_user!("granted")
    @open = create_folder!(library: @library, parent: create_folder!(library: @library, name: "tasks"), name: "open")
    @shared = create_folder!(library: @library, name: "Shared")
    @drafts = create_folder!(library: @library, parent: @shared, name: "Drafts")
    grant!(@person, @open)
    grant!(@person, @shared, role: "editor")
  end

  test "a custom member is offered the folders a grant writes in, no root and nothing else" do
    component = Folders::PlaceFieldComponent.new(form: nil, library: @library, member: false, viewer: @person)

    assert_equal [[@shared.path, @shared.id], [@drafts.path, @drafts.id]], component.folder_options
    refute component.root_offered?
  end

  test "a viewer with an editor grant is offered the same, whatever else they read" do
    @library.library_memberships.find_by!(user: @person).update!(role: "viewer")
    component = Folders::PlaceFieldComponent.new(form: nil, library: @library, viewer: @person)

    assert_equal [@shared.path, @drafts.path], component.folder_options.map(&:first)
    refute component.root_offered?
  end

  test "a member whose role writes is offered the library, and the root" do
    component = Folders::PlaceFieldComponent.new(form: nil, library: @library, viewer: @admin)
    paths = component.folder_options.map(&:first)

    assert_includes paths, "tasks/open"
    assert_includes paths, @drafts.path
    assert component.root_offered?
  end

  test "with nobody named, a member is offered the library and anyone else nothing" do
    assert_includes Folders::PlaceFieldComponent.new(form: nil, library: @library).folder_options.map(&:first), "tasks/open"

    nobody = Folders::PlaceFieldComponent.new(form: nil, library: @library, member: false)
    assert_empty nobody.folder_options
    refute nobody.root_offered?
  end
end
