# frozen_string_literal: true

# What a host puts in one of a mirror source's slots that draw inside its
# fields (Mirrors::SourceComponent: `credential_field` and `extra_settings`).
# A slot is filled before the form exists, so it is given a builder, which the
# source calls with the nested fields when it draws the slot: `fields` is the
# git_source_attributes builder on a form, and nil where the source is only
# shown.
#
#   with_credential_field(builder: ->(fields) {
#     TokenFieldComponent.new(fields: fields)
#   })
class Mirrors::FieldsSlot < FactorinLibrary::Component
  def initialize(builder:)
    @builder = builder
  end

  # What to render inside these fields.
  def for(fields) = @builder.call(fields)

  def call = ""
end
