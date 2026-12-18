# frozen_string_literal: true

# A labeled row that shows a summary of a setting and opens, in place, to the
# controls that change it: "Skills  summarize-thread, github-search   Edit".
# Opened, the summary gives way to the editor and Edit reads Done.
#
# A <details> on the shared collapsible controller, so it opens and closes
# like every other disclosure in the library, and another controller opens it
# by setting the element's `open`.
class Ui::InlineDisclosureComponent < FactorinLibrary::Component
  renders_one :summary
  renders_one :editor

  def initialize(label:, edit_label: I18n.t("factorin_library.ui.inline_disclosure.edit"),
    done_label: I18n.t("factorin_library.ui.inline_disclosure.done"), container_classes: "")
    @label = label
    @edit_label = edit_label
    @done_label = done_label
    @container_classes = container_classes
  end

  attr_reader :label, :edit_label, :done_label, :container_classes
end
