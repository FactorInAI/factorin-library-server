# frozen_string_literal: true

class Pages::PropertyTextComponent < FactorinLibrary::Component
  def initialize(form:, field:, label:, value: nil, required: false, readonly: false, placeholder: nil, container_classes: "")
    @form = form
    @field = field
    @label = label
    @value = value
    @required = required
    @readonly = readonly
    @placeholder = placeholder
    @container_classes = container_classes
  end

  attr_reader :form, :field, :label, :value, :required, :readonly, :placeholder, :container_classes
end
