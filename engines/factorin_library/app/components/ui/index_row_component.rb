# frozen_string_literal: true

# Base wrapper for a single index-page row: a filled "pill" with a left
# content cluster (the default block) and an optional right-hand actions/meta
# slot. Domain components render their own content inside; this owns only the
# shared chrome. Callers may spread root attributes (id, data-*, Stimulus
# controllers) via html_attributes.
class Ui::IndexRowComponent < FactorinLibrary::Component
  renders_one :actions

  def initialize(html_attributes: {})
    @html_attributes = html_attributes
  end

  attr_reader :html_attributes
end
