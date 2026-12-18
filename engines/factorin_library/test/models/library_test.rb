require "test_helper"

# The library is the place: its slug.
class LibraryTest < ActiveSupport::TestCase
  # ── Slugs ──────────────────────────────────────────────────────────────────

  test "allocate_slug returns desired slug when available" do
    assert_equal "brandnewslug", Library.allocate_slug("brandnewslug")
  end

  test "allocate_slug sanitizes input, preserving case" do
    assert_equal "Hello-World", Library.allocate_slug("Hello_World!")
  end

  test "allocate_slug appends counter when slug is taken" do
    library_named("Taken").update!(slug: "takenslug")
    assert_equal "takenslug2", Library.allocate_slug("takenslug")
  end

  test "allocate_slug keeps incrementing past multiple taken slugs" do
    library_named("Popular").update!(slug: "popular")
    library_named("Popular Too").update!(slug: "popular2")
    assert_equal "popular3", Library.allocate_slug("popular")
  end

  # "settings" is one of the core's own reserved slugs, so it is reserved in
  # every host.
  test "allocate_slug skips reserved slugs" do
    result = Library.allocate_slug("settings")
    assert_not_equal "settings", result
    assert_not Library.reserved_slugs.include?(result)
  end

  test "allocate_slug with excluding: allows the excluded library's own slug" do
    library = library_named("Excluded")
    result = Library.allocate_slug(library.slug, excluding: library.id)
    assert_equal library.slug, result
  end

  test "generate_slug uses allocate_slug for uniqueness" do
    library_named("Taken Name").update!(slug: "Test-Name")
    # "Test-Name" is taken (case-insensitively), so allocate_slug appends a counter
    slug = library_named("Test Name").slug
    assert_not_equal "Test-Name", slug
    assert slug.start_with?("Test-Name")
  end

  test "slug is required" do
    library = Library.new # No name, so generate_slug won't create one
    library.slug = nil
    library.valid?
    assert_includes library.errors[:slug], "can't be blank"
  end

  test "slug must be unique" do
    library_named("Unique").update!(slug: "unique-slug")
    library = Library.new(name: "Test", slug: "unique-slug")
    assert_not library.valid?
    assert_includes library.errors[:slug], "has already been taken"
  end

  test "slug uniqueness is case-insensitive" do
    library_named("Acme Corp").update!(slug: "Acme")
    library = Library.new(name: "Test", slug: "acme")
    assert_not library.valid?
    assert_includes library.errors[:slug], "has already been taken"
  end

  test "slug format allows mixed case" do
    library = Library.new(name: "Test")
    %w[Acme MyOrg GitHub user1 My-Library].each do |slug|
      library.slug = slug
      library.valid?
      assert_empty library.errors[:slug], "#{slug} should be valid"
    end
  end

  test "slug format validation" do
    library = Library.new(name: "Test")

    # Valid slugs (minimum length is Library::SLUG_LENGTH.min)
    %w[user1 my-library my_library ab1].each do |slug|
      library.slug = slug
      library.valid?
      assert_empty library.errors[:slug], "#{slug} should be valid"
    end

    # Invalid slugs — including too-short (a, ab are below the 3-char minimum)
    %w[-invalid invalid- _invalid invalid_ a ab --double].each do |slug|
      library.slug = slug
      library.valid?
      assert_not_empty library.errors[:slug], "#{slug} should be invalid"
    end
  end

  test "find_by_slug! is case-insensitive" do
    library = library_named("Acme Corp")
    library.update!(slug: "Acme")
    assert_equal library, Library.find_by_slug!("acme")
    assert_equal library, Library.find_by_slug!("ACME")
    assert_equal library, Library.find_by_slug!("Acme")
  end

  test "find_by_slug! raises RecordNotFound for missing slug" do
    assert_raises(ActiveRecord::RecordNotFound) { Library.find_by_slug!("does-not-exist") }
  end

  test "slug cannot be reserved word" do
    library = Library.new(name: "Test", slug: "settings")
    assert_not library.valid?
    assert_includes library.errors[:slug], "is reserved"
  end

  test "slug is reserved without regard to case" do
    library = Library.new(name: "Test", slug: "SETTINGS")
    assert_not library.valid?
    assert_includes library.errors[:slug], "is reserved"
  end

  private

  def library_named(name) = create_library!(name: name, owner: create_user!("owner"))
end
