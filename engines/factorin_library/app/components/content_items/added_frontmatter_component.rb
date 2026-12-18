# frozen_string_literal: true

# Displays any frontmatter keys that are not consumed by the library: not
# name, description or license, and not the requirement declaration
# (RequirementsDeclaration::KEY), which the requirement pickers show as what it
# is. Readonly-only — user frontmatter is authored by editing MD files
# directly, not through the UI.
class ContentItems::AddedFrontmatterComponent < FactorinLibrary::Component
  KNOWN_KEYS = %w[name description license].freeze

  def initialize(facade:, readonly: false)
    @facade = facade
    @readonly = readonly
  end

  def render?
    @readonly && @facade.present? && added_frontmatter.any?
  end

  def added_frontmatter
    @added_frontmatter ||= RequirementsDeclaration.write_into((@facade.frontmatter || {}).except(*KNOWN_KEYS), nil)
  end

  def yaml_content
    added_frontmatter.to_yaml.sub(/\A---\n/, "").strip
  end
end
