# frozen_string_literal: true

# An address a library was at before its slug changed. A request to it is
# sent to the same page under the current slug (LibraryContext), and no other
# library may take it while it stands. Library writes one on every slug
# change and removes it when the library takes the slug back.
class LibrarySlugRedirect < ApplicationRecord
  belongs_to :library

  scope :by_normalized_slug, ->(slug) { where("lower(library_slug_redirects.slug) = ?", slug.to_s.strip.downcase) }
end
