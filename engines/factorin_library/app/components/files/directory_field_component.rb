# frozen_string_literal: true

# Generic directory selector for file forms.
class Files::DirectoryFieldComponent < FactorinLibrary::Component
  def initialize(form:, field:, value:, dirs: [], readonly: false, container_classes: "")
    @form = form
    @field = field
    @value = value
    @dirs = dirs
    @readonly = readonly
    @container_classes = container_classes
  end

  attr_reader :form, :field, :value, :dirs, :readonly, :container_classes

  def all_options
    dirs.uniq.sort
  end

  def custom?
    value.present? && !all_options.include?(value)
  end

  def select_value
    custom? ? "__custom__" : value
  end
end
