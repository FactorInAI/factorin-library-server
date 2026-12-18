# frozen_string_literal: true

# Renders the input and output JSON schema editors for a prompt form.
# Wraps two JsonSchemaEditorComponent instances so callers have a single
# render call for both schema fields.
class Prompts::SchemasSectionComponent < FactorinLibrary::Component
  def initialize(form:, prompt:, readonly: false, container_classes: "")
    @form = form
    @prompt = prompt
    @readonly = readonly
    @container_classes = container_classes
  end

  attr_reader :form, :prompt, :readonly, :container_classes

  def render?
    !readonly || prompt.input_schema.present? || prompt.output_schema.present?
  end
end
