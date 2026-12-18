class PromptIndex < ApplicationRecord
  self.table_name = "prompt_indexes"

  belongs_to :content_item
  belongs_to :library

  include IndexRow

  # nil folder = the library's root.
  belongs_to :folder, optional: true

  include NameScopes

  # Matched on the path as well, so a folder is a way to find a prompt: typing
  # "tasks" reaches everything filed under tasks/, as in any file search.
  def self.searchable_name_columns = %w[name path]

  # Archived rows stay in the table (the indexer re-stamps them); listings opt in with .active.
  scope :active, -> { where(is_archived: false) }
  scope :archived, -> { where(is_archived: true) }

  # Library-root-relative path (folder path + name), denormalized by the indexer.
  def to_param
    path
  end
end
