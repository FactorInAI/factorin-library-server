# frozen_string_literal: true

# The number beside a label that says how many of the thing there are — how
# many notes a library holds under its "Notes" heading, how many are behind a
# tab.
#
# Absent rather than "0" when there is nothing to count, so a label is quiet
# when there is nothing behind it; the caller's empty state says "none" in
# words. Not Ui::KindBadgeComponent — that says what a thing IS, and a count is
# not a kind — but the same informational pair from Ui::Pill, because a number
# of things is exactly what `info` is for.
class Ui::CountBadgeComponent < FactorinLibrary::Component
  CLASSES = "ms-1.5 inline-block rounded-full px-1.5 py-px text-label-sm tabular-nums " \
    "#{Ui::Pill::FILLS[:info]} #{Ui::Pill::TYPE}".freeze

  def initialize(count:)
    @count = count.to_i
  end

  attr_reader :count

  def render? = count.positive?
end
