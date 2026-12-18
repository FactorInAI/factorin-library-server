# frozen_string_literal: true

class Ui::CodeEditorComponent < FactorinLibrary::Component
  def initialize(form:, field_name:, value: nil, textarea_id: nil, readonly: false, language: nil)
    @form = form
    @field_name = field_name
    @value = value
    @textarea_id = textarea_id || "#{form.object_name}_#{field_name}"
    @readonly = readonly
    @language = language
  end

  attr_reader :form, :field_name, :value, :textarea_id, :readonly, :language

  # Speech to text at the cursor, for a markdown body someone is writing
  # (dictation_controller.js).
  def dictation? = !readonly && language.to_s == "markdown"
end
