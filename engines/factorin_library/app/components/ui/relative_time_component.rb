# frozen_string_literal: true

# A history row's timestamp: relative in the row ("3 hours ago"), absolute on
# hover, machine-readable in `datetime`. Every history feed draws one.
#
# `empty` is what to say when there is no time yet — a run that has not
# started, say. With neither, nothing renders.
class Ui::RelativeTimeComponent < FactorinLibrary::Component
  def initialize(at:, empty: nil)
    @at = at
    @empty = empty
  end

  attr_reader :at, :empty

  def render? = at.present? || empty.present?

  def label
    at ? t("factorin_library.ui.relative_time.ago", time: helpers.time_ago_in_words(at)) : empty
  end

  def absolute
    at&.strftime(t("factorin_library.ui.relative_time.absolute_format"))
  end
end
