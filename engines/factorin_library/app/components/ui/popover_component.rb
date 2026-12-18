# frozen_string_literal: true

# A hover popover that opens above its trigger. `align` says which edge the
# panel hangs from: `:start` grows to the right of the trigger, `:end` grows to
# the left, for a trigger near the right edge of the page or a column.
#
# The panel sits `mb-2` above the trigger, and its `after:` strip fills that
# gap, so the pointer crossing from the trigger to the panel never leaves the
# controller's element and the panel stays open for the controls inside it.
class Ui::PopoverComponent < FactorinLibrary::Component
  renders_one :popover_trigger
  renders_one :popover_content

  ALIGN_CLASSES = {
    start: "left-full -translate-x-1/12",
    end: "right-0"
  }.freeze

  def initialize(align: :start, width: "w-96")
    @align = align
    @width = width
  end

  attr_reader :width

  def align_classes
    ALIGN_CLASSES.fetch(@align)
  end
end
