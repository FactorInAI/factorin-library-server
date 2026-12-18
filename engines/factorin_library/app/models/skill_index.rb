class SkillIndex < ApplicationRecord
  self.table_name = "skill_indexes"

  # A skill is a Folder with kind "skill"; its index rows key by folder id.
  belongs_to :folder
  belongs_to :library

  include IndexRow

  include NameScopes

  # Matched on the path as well, so a folder is a way to find a skill: typing
  # "tasks" reaches everything filed under tasks/, as in any file search.
  def self.searchable_name_columns = %w[name description path]

  # Archived rows stay in the table (the indexer re-stamps them); listings opt in with .active.
  scope :active, -> { where(is_archived: false) }
  scope :archived, -> { where(is_archived: true) }

  # Library-root-relative path of the skill folder, denormalized by the indexer.
  def to_param
    path
  end
end
