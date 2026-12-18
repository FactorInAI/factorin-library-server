# frozen_string_literal: true

# One thing a prompt or a skill requires, as its file declares it.
#
#   content      the declaring file: a prompt (ContentItem) or a skill (Folder)
#   requirement  a skill (Folder), or whatever the host resolves an integration
#                reference to; nil while the reference names nothing here,
#                which is what unresolved means
#   reference    the reference as the file writes it: a skill path relative to
#                the declaring file's folder, or an integration's locator URL
#
# A prompt requires skills and integrations; a skill requires integrations
# only. The rows are the indexer's projection of the declaration
# (RequirementsProjector), and nothing else writes them. Deleting a required
# record leaves its rows unresolved (ContentRequirement.unresolve!), so whatever
# reads the requirements sees it missing rather than finding nothing at all.
class ContentRequirement < ApplicationRecord
  CONTENT_TYPES = %w[ContentItem Folder].freeze
  SKILL_TYPE = "Folder"

  # What a requirement row may point at: a skill, and the host's integration
  # class where it has one (FactorinLibrary.config.integration_type).
  def self.requirement_types = [SKILL_TYPE, FactorinLibrary.config.integration_type].compact

  belongs_to :library
  belongs_to :content, polymorphic: true
  belongs_to :requirement, polymorphic: true, optional: true

  validates :content_type, inclusion: {in: CONTENT_TYPES}
  validates :requirement_type, inclusion: {in: ->(_) { requirement_types }}
  validates :reference, presence: true, uniqueness: {scope: [:content_type, :content_id]}

  scope :skills, -> { where(requirement_type: SKILL_TYPE) }
  # None in a host with no integrations.
  scope :integrations, -> { where(requirement_type: FactorinLibrary.config.integration_type) }
  scope :resolved, -> { where.not(requirement_id: nil) }
  scope :unresolved, -> { where(requirement_id: nil) }

  # Unresolved rows whose reference names `record`, now that it is here.
  def self.resolve!(record, reference)
    where(requirement_type: record.class.name, requirement_id: nil, reference: reference)
      .update_all(requirement_id: record.id, updated_at: Time.current)
  end

  # The rows naming `record` keep their reference and lose their target. Not
  # dependent: :nullify, which would clear requirement_type as well.
  def self.unresolve!(record)
    where(requirement_type: record.class.name, requirement_id: record.id).update_all(requirement_id: nil, updated_at: Time.current)
  end

  def skill? = requirement_type == SKILL_TYPE

  def integration? = requirement_type.present? && requirement_type == FactorinLibrary.config.integration_type

  def resolved? = requirement_id.present?
end
