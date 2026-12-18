# frozen_string_literal: true

# What kept a form from saving, at the head of the form: the record's errors as
# an error alert (Ui::AlertComponent), inset from the form's edges. Nothing at
# all when there are none.
#
#   render Ui::FormErrorsComponent.new(errors: form.object.errors)
class Ui::FormErrorsComponent < FactorinLibrary::Component
  def initialize(errors: [])
    @errors = errors || []
  end

  attr_reader :errors

  def render? = errors.any?
end
