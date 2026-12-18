# frozen_string_literal: true

# A pill holding a name: a skill a prompt requires, or anything a host lists
# the same way. Its classes are public (.container_classes, .remove_classes)
# so a chip a script clones from a <template>, and a host's richer chip, wear
# exactly the same pill rather than hand-rolling their own Tailwind.
#
#   render Ui::ChipComponent.new(label: "summarize-thread", tone: :info)
class Ui::ChipComponent < FactorinLibrary::Component
  # Pill shell shared by every chip: shape + uniform vertical padding.
  BASE = "inline-flex items-center rounded-full py-0.5"

  SIZES = {
    sm: "text-body-sm gap-1",
    md: "text-body-md gap-1.5"
  }.freeze

  # Symmetric padding normally; when removable the right side tightens so the ×
  # button nests inside the pill instead of floating past its edge.
  PAD = {sm: "px-2", md: "px-2.5"}.freeze
  PAD_REMOVABLE = {sm: "pl-2 pr-1", md: "pl-2.5 pr-1.5"}.freeze

  # Tone → pill colors. Literal strings so Tailwind keeps them.
  TONES = {
    info: "bg-info-container text-info",
    neutral: "bg-muted text-muted-foreground"
  }.freeze

  # Remove-button color per tone (base shape is shared below).
  REMOVE_CLASSES = {
    info: "text-info hover:text-foreground",
    neutral: "text-disabled-foreground hover:text-muted-foreground"
  }.freeze

  # Full pill classes for a chip's shell.
  def self.container_classes(tone: :neutral, size: :md, removable: false)
    tone = :neutral unless TONES.key?(tone)
    size = :md unless SIZES.key?(size)
    [BASE, SIZES.fetch(size), (removable ? PAD_REMOVABLE : PAD).fetch(size), TONES.fetch(tone)].join(" ")
  end

  # Remove ("×") button classes for a tone, so every chip's remove control
  # wears the same color.
  def self.remove_classes(tone = :neutral)
    tone = :neutral unless REMOVE_CLASSES.key?(tone)
    "rounded-full leading-none #{REMOVE_CLASSES.fetch(tone)}"
  end

  def initialize(label:, tone: :neutral, size: :md)
    @label = label
    @tone = tone
    @size = size
  end

  def call
    tag.span(@label, class: self.class.container_classes(tone: @tone, size: @size))
  end
end
