# frozen_string_literal: true

require "test_helper"

# A library's former slugs: each one it leaves is kept, sending readers on,
# and stays its own until it takes it back.
class LibrarySlugRedirectTest < ActiveSupport::TestCase
  setup do
    @owner = create_user!("owner")
    @library = create_library!(name: "Orchard", owner: @owner)
    @library.update!(slug: "orchard")
  end

  test "a slug change keeps the slug it left" do
    @library.update!(slug: "grove")

    assert_equal ["orchard"], @library.slug_redirects.pluck(:slug)
  end

  test "a former slug is not another library's to take, in any case" do
    @library.update!(slug: "grove")
    other = create_library!(name: "Other", owner: @owner)

    assert_not other.update(slug: "ORCHARD")
    assert_includes other.errors[:slug], "has already been taken"
    assert_not_equal "orchard", Library.allocate_slug("orchard").downcase
  end

  test "taking a former slug back removes it, and leaves the one it moved from" do
    @library.update!(slug: "grove")
    @library.update!(slug: "orchard")

    assert_equal ["grove"], @library.reload.slug_redirects.pluck(:slug)
  end

  test "a change of case alone keeps nothing" do
    @library.update!(slug: "Orchard")

    assert_empty @library.slug_redirects
  end

  test "a library's former slugs go with it" do
    @library.update!(slug: "grove")
    @library.destroy!

    assert_not LibrarySlugRedirect.by_normalized_slug("orchard").exists?
  end
end
