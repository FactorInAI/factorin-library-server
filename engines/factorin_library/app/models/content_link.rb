# frozen_string_literal: true

# One link a note or prompt writes in its body, as the indexer last read it.
#
#   source_item  the file the link is written in (source_id)
#   target     what it resolves to: a file (target_item) or a skill
#              (target_folder), or neither while it resolves to nothing,
#              which is what broken means
#   reference  the link's target as the body writes it (`../Notes/plan.md`,
#              `plan`), one row per distinct reference
#
# The body is the only place a link is written: these rows are its
# projection (LinkProjector), rebuilt from the files at any time, and nothing
# else writes them. Which files link to a moved file is read here
# (LinkRewriter), and what links to a file (its backlinks) and which links are
# broken are read here too, always cut to what the reader reaches.
class ContentLink < ApplicationRecord
  belongs_to :library
  belongs_to :source_item, class_name: "ContentItem", foreign_key: :source_id, inverse_of: :outgoing_links
  belongs_to :target_item, class_name: "ContentItem", optional: true
  belongs_to :target_folder, class_name: "Folder", optional: true

  validates :reference, presence: true, uniqueness: {scope: :source_id}

  scope :resolved, -> { where.not(target_item_id: nil).or(where.not(target_folder_id: nil)) }
  scope :broken, -> { where(target_item_id: nil, target_folder_id: nil) }

  # The links that point at `record`, a ContentItem or a skill's Folder.
  def self.to(record)
    record.is_a?(Folder) ? where(target_folder_id: record.id) : where(target_item_id: record.id)
  end

  # The links that are broken for a reader who reaches `items` (content
  # items) and `folders`: those naming nothing, and those naming a file or a
  # skill the reader does not reach, which read the same, so a broken link
  # never tells whether something is there.
  def self.broken_for(items, folders)
    broken
      .or(where.not(target_item_id: nil).where.not(target_item_id: items.select(:id)))
      .or(where.not(target_folder_id: nil).where.not(target_folder_id: folders.select(:id)))
  end

  # The links whose source `items` (a relation of content items) holds, so a
  # reader sees a link only from a file they can read.
  def self.written_in(items) = where(source_id: items.select(:id))

  # What the link resolves to, or nil when it is broken.
  def target = target_item || target_folder

  def broken? = target_item_id.nil? && target_folder_id.nil?
end
