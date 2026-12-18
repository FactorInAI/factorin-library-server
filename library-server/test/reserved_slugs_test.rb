require "test_helper"

# Every first segment this server routes is one no library can take, or a
# request for it would be read as somebody's library (Library.reserved_slugs).
class ReservedSlugsTest < ActiveSupport::TestCase
  test "no route of this server's can be read as a library's slug" do
    segments = Rails.application.routes.routes
      .filter_map { it.path.spec.to_s[%r{\A/([^/(:*]+)}, 1] }
      .uniq
      .select { it.match?(Library::SLUG_FORMAT) && Library::SLUG_LENGTH.cover?(it.length) }

    assert_includes segments, "login"
    assert_empty segments - Library.reserved_slugs, "a route's first segment a library could take as its slug"
  end
end
