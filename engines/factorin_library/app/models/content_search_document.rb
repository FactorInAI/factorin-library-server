# frozen_string_literal: true

# What a ranked search reads for one content item: its name, the body of its
# current version and its frontmatter, wherever the file keeps it (beside the
# body, or as a block at the top of it). The table generates `search_vector`
# from the three (the name weighted above the body, the body above the
# frontmatter), which LibrarySearcher ranks with ts_rank_cd.
#
# A projection of the current version, written by the indexers on every save
# (.project!) and rebuilt from the files at any time (.rebuild!). A file
# inside a skill has a row too, as it is searched like any other.
class ContentSearchDocument < ApplicationRecord
  # The most of a body a document keeps. A tsvector holds at most a megabyte
  # of lexemes, and a body longer than this is not a note a search ranks by
  # its last page.
  BODY_LIMIT = 200_000

  # The text search configuration the generated column is built with, which
  # every query against it names too.
  CONFIG = "english"

  belongs_to :library
  belongs_to :content_item

  # The row for `item` made to match its current version.
  def self.project!(item)
    row = find_or_initialize_by(content_item_id: item.id)
    row.assign_attributes(library_id: item.library_id, **contents_of(item))
    row.save! if row.changed?
    row
  end

  # Each item read again under its hold, in a transaction of its own, so a
  # rename or a save landing in the middle is either read or waited for, and
  # never written over by an older read of the item.
  def self.rebuild!(library)
    ContentItem.where(library: library).pluck(:id).each do |id|
      ContentItem.transaction do
        ContentItem.uncached do
          item = VersionGuard.held.find_by(id: id)
          project!(item) if item
        end
      end
    end
  end

  # An attachment is found by its name alone: its payload points at storage,
  # and a key nobody wrote is nothing to search.
  def self.contents_of(item)
    return {name: item.name, body: "", frontmatter: {}} if item.kind == "attachment"

    facade = item.to_facade
    {
      name: item.name,
      body: facade.payload["body"].to_s.first(BODY_LIMIT),
      frontmatter: frontmatter_json(facade.frontmatter)
    }
  end

  # Frontmatter as JSON: a date YAML read as one is its ISO string, which is
  # what a filter on it is written as.
  def self.frontmatter_json(frontmatter)
    frontmatter.is_a?(Hash) ? frontmatter.as_json : {}
  end
end
