# frozen_string_literal: true

# The page a person gets instead of a form, when what they opened makes
# something in a library closed to writes (Library#read_only?, ReadOnlyGuard):
# a new thing cannot be shown as existing read-only content, so the page says
# why nothing can be made.
#
# A host adds to it from a module prepended through the
# :factorin_library_read_only_page_component load hook, reading #library:
#
#   notice  what is said instead of the closed library's reason, such as the
#           way to open it again. Empty, the page says why it is closed
#           (FactorinLibrary.config.closed_library_message).
class FactorinLibrary::ReadOnlyPageComponent < FactorinLibrary::Component
  renders_one :notice

  def initialize(library:)
    @library = library
  end

  attr_reader :library

  # What the page is titled, and what it says above the reason.
  def title = I18n.t("factorin_library.ui.read_only_page.title")

  def closed_message = FactorinLibrary.config.closed_library_message.call(library).to_s.upcase_first

  ActiveSupport.run_load_hooks(:factorin_library_read_only_page_component, self)
end
