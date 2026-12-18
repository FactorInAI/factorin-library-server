# frozen_string_literal: true

# A file's name, typed inline on its edit page.
# The `filename-validator` Stimulus controller holds it to the rules a name
# follows (letters, numbers, hyphens, underscores and dots, starting with a
# letter or number, with an extension, and no consecutive dots or hyphens)
# as it is typed.
class Files::NameFieldComponent < FactorinLibrary::Component
  # @param form [ActionView::Helpers::FormBuilder] The parent form builder
  # @param field [Symbol] Field name (default :filename)
  # @param value [String, nil] Current filename value
  # @param readonly [Boolean] Whether the field is read-only
  # @param container_classes [String] Additional CSS classes for the container
  def initialize(form:, field: :filename, value: nil, readonly: false, container_classes: "")
    @form = form
    @field = field
    @value = value
    @readonly = readonly
    @container_classes = container_classes
  end

  attr_reader :form, :field, :value, :readonly, :container_classes
end
