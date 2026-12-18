# frozen_string_literal: true

# Component for rendering JSON schema as a table
# Used to display input/output schemas for prompts
class Prompts::SchemaTableComponent < FactorinLibrary::Component
  # tone: which schema this is ("input_schema", "output_schema"), for its
  # color; the label's when not given.
  def initialize(schema:, label: nil, tone: nil)
    @schema = schema
    @label = label
    @tone = tone
  end

  attr_reader :schema, :label

  def render?
    properties.any?
  end

  def properties
    schema&.dig("properties") || {}
  end

  def tone = (@tone || label).to_s.downcase

  def table_color_classes
    case tone
    when /input/
      "bg-info-container border-border"
    when /output/
      "bg-success-container border-success/20"
    else
      "bg-muted bg-card/30 border-border"
    end
  end

  def thead_color_classes
    case tone
    when /input/
      "bg-info-container border-border"
    when /output/
      "bg-success-container border-success/20"
    else
      "bg-muted bg-card/30 border-border"
    end
  end

  def tbody_color_classes
    case tone
    when /input/
      "bg-info-container divide-border"
    when /output/
      "bg-success-container divide-success/20"
    else
      "bg-muted bg-card/30 divide-border"
    end
  end
end
