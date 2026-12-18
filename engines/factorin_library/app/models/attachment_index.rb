class AttachmentIndex < ApplicationRecord
  self.table_name = "attachment_indexes"

  belongs_to :content_item
  belongs_to :library

  include IndexRow

  # nil folder = the library's root.
  belongs_to :folder, optional: true

  # Archived rows stay in the table (the indexer re-stamps them); listings opt in with .active.
  scope :active, -> { where(is_archived: false) }
  scope :archived, -> { where(is_archived: true) }

  # Library-root-relative path (folder path + name), denormalized by the indexer.
  def to_param
    path
  end
end
