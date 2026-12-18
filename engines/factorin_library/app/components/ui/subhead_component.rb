# frozen_string_literal: true

# The subhead over one section of a page: a `subhead-label` on a rule, with the
# section's actions at the far end of the same line — "Notes … Add note | View
# all" on the library page.
#
# One component so the pages cannot drift: the rule, the label's size and the
# room the actions take are decided here. The block is what follows the title
# inside the heading — a kind or count badge — and `actions` is the link row.
# The row is drawn even when empty so a header with nothing to offer stands as
# tall as one that does.
#
# level: the heading element. A page's own sections are its h2s, which is what
# every caller passes; a section nested under one of those h2s takes 3.
#
# This is the small uppercase label that divides a page into sections, not a
# card's own title.
class Ui::SubheadComponent < FactorinLibrary::Component
  renders_one :actions

  def initialize(title:, level: 2, id: nil)
    @title = title
    @level = level.to_i
    @id = id
  end

  attr_reader :title, :id

  def heading_tag = :"h#{@level}"
end
