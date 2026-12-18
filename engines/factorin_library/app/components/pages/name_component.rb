# frozen_string_literal: true

class Pages::NameComponent < FactorinLibrary::Component
  renders_one :prefix

  def initialize(form:, value: nil, readonly: false, field: :name, heading: nil)
    @form = form
    @value = value
    @readonly = readonly
    @field = field
    @heading = heading
  end

  def prefix?
    prefix.present?
  end

  attr_reader :form, :value, :readonly, :field

  def heading = @heading || t("factorin_library.pages.name.heading")
end
