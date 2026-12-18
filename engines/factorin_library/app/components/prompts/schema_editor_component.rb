# frozen_string_literal: true

class Prompts::SchemaEditorComponent < FactorinLibrary::Component
  # The JSON Schema types a property may take, as [label, type] pairs.
  PROPERTY_TYPES = [
    ["String", "string"],
    ["Number", "number"],
    ["Integer", "integer"],
    ["Boolean", "boolean"],
    ["Array", "array"]
  ].freeze

  def initialize(form:, field:, label: nil, schema_value: {}, readonly: false)
    @form = form
    @field = field
    @label = label || I18n.t("factorin_library.prompts.schema_editor.default_label")
    @schema_value = schema_value.presence || {}
    @readonly = readonly
  end

  attr_reader :form, :field, :label, :schema_value, :readonly

  def field_name
    "#{form.object_name}[#{field}]"
  end

  # A row's field id, for the label above it. The row is a template the
  # editor clones, substituting __PROPERTY_ID__, so each copy's ids are its
  # own; the form's field id keeps the input and output editors apart.
  def row_field_id(part)
    "#{form.field_id(field)}___PROPERTY_ID___#{part}"
  end

  # Which of the two schemas this is, for its color: read off the field
  # (input_schema, output_schema) rather than the label, which is translated.
  def tone = field.to_s

  def color_classes
    case tone
    when /input/
      "bg-info-container"
    when /output/
      "bg-success-container"
    else
      "bg-muted bg-card/30"
    end
  end
end
