# frozen_string_literal: true

# Responsive stacked-list row used by all history variants.
#
# The row intentionally avoids fixed column spans. Instead it models history entries
# as a small primary cluster (leading marker, title, optional subtitle/details) plus
# a secondary cluster (timestamp/actions) that stacks cleanly on narrow screens and
# aligns to the right on larger screens.
class Ui::FeedRowComponent < FactorinLibrary::Component
  renders_one :leading
  renders_one :title
  renders_one :subtitle
  renders_many :details
  # Prose about the entry — a version's message — on its own line below the
  # details, since the details row wraps attribution chips side by side and a
  # sentence among them reads as one more chip.
  renders_one :note
  # Something to open below the entry, such as a disclosure of what a trigger
  # firing carried. Drawn as given, so it keeps its own whitespace.
  renders_one :expansion
  renders_one :actions
  renders_one :timestamp
end
