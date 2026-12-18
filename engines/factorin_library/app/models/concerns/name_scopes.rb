# frozen_string_literal: true

# The two things every named row gets asked for by a listing: find me by what I
# typed, and put yourselves in order.
#
#   search_by_name(query) — case-insensitive substring match over
#     `searchable_name_columns` (just `name` unless the model says otherwise).
#     The query is a literal, not a pattern: "100%" finds "100%" and nothing
#     else, because a person typing a wildcard is searching FOR it, not with it.
#     Blank means "everything", so a caller can chain it unconditionally.
#   alphabetical — LOWER(name) order, so "apple" and "Banana" sort as people
#     expect rather than by byte value.
#
# One scope, many callers: controllers never write ILIKE themselves.
module NameScopes
  extend ActiveSupport::Concern

  included do
    scope :alphabetical, -> { order(Arel.sql("LOWER(#{table_name}.name) ASC")) }

    scope :search_by_name, ->(query) {
      query = query.to_s.strip
      next all if query.blank?

      clauses = searchable_name_columns.map { |column| "#{table_name}.#{column} ILIKE :q" }
      where(clauses.join(" OR "), q: like_pattern(query))
    }
  end

  class_methods do
    # Override to widen the match (e.g. name and description).
    def searchable_name_columns = %w[name]

    # A LIKE pattern that matches the query as a substring and nothing more.
    def like_pattern(query) = "%#{sanitize_sql_like(query.to_s)}%"
  end
end
