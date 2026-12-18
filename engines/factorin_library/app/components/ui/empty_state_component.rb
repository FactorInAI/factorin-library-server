# frozen_string_literal: true

# What a place says when it holds nothing. Two looks, one component, so the
# words and their tone are decided here:
#
# :line (the default) — one quiet sentence where the rows would be ("No notes
#   yet."), in the disabled tone, italic, and nothing else. Not a panel, not
#   centered, no advice: the section's Add link is the next step and already
#   sits above it. A list's empty state.
#
# :panel — a centered block that stands in for a whole pane: an optional icon
#   (a glyph name, drawn by Ui::IconComponent), the message, a description
#   that says why, and an optional `action`. For a page or a tab that has
#   nothing to show at all.
#
#   render Ui::EmptyStateComponent.new(message: "No notes yet.")
#   render Ui::EmptyStateComponent.new(variant: :panel, message: "Nothing here",
#     description: "Files appear here once they are added.", icon: :folder)
class Ui::EmptyStateComponent < FactorinLibrary::Component
  VARIANTS = %i[line panel].freeze

  renders_one :action

  def initialize(message:, variant: :line, description: nil, icon: nil)
    @variant = variant.to_sym
    raise ArgumentError, "unknown empty state variant: #{variant}" unless VARIANTS.include?(@variant)

    @message = message
    @description = description
    @icon = icon
  end

  attr_reader :message, :description, :icon

  def line? = @variant == :line
end
