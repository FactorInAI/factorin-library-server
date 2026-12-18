# frozen_string_literal: true

# A section a host adds to the properties of an item's or a folder's page
# (ContentItems::PageComponent, Folders::PageComponent, `property_sections`).
# The section is drawn inside the page's form, so it is given the form and
# whether the page is read-only when the page draws it: `builder` is called
# with both and returns what to render.
#
# edits: whether the section has something the viewer may change. A page
# whose own fields are all read-only (a mirrored skill) offers Edit only when
# a section says it has something to edit.
#
#   with_property_section(edits: true, builder: ->(form, readonly) {
#     MySectionComponent.new(form: form, readonly: readonly)
#   })
class Pages::PropertySection < FactorinLibrary::Component
  def initialize(builder:, edits: false)
    @builder = builder
    @edits = edits
  end

  def edits? = @edits

  # What to render for this form, read-only or not.
  def for(form, readonly) = @builder.call(form, readonly)

  def call = ""
end
