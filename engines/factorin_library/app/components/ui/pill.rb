# frozen_string_literal: true

# The one pill recipe: the classes every small word or number on a filled
# ground is drawn from. Ui::StatusBadgeComponent, Ui::KindBadgeComponent and
# Ui::CountBadgeComponent each draw a different shape from it, and a host's
# own chips may take its shape as well, so a tone or the type that keeps a
# pill out of its heading's rule is decided here once.
module Ui::Pill
  # A rounded, bordered pill that never wraps. The border's width is here and
  # its color is the tone's: a tone that sets a border color without a width
  # draws nothing.
  SHAPE = "inline-flex items-center rounded-full border whitespace-nowrap"

  # `font-sans normal-case tracking-normal` is not decoration. A pill sits
  # inside headings and `.subhead-label`: the label rule is `uppercase
  # tracking-wider`, and `h1`-`h3` are set in the serif. A pill that inherits
  # either reads as a shouted, spaced-out word nobody shouted, or as a word set
  # in the heading's face.
  TYPE = "font-medium font-sans normal-case tracking-normal"

  # Color marks what needs your attention, in five tones:
  #
  #   danger   it ended badly, or was refused
  #   success  it ended well, or is the one in force
  #   warning  it is waiting on you
  #   info     it is happening right now, or says what a thing is
  #   neutral  true, and inert
  #
  # The ground and the ink of each.
  FILLS = {
    danger: "bg-danger-container text-danger",
    success: "bg-success-container text-success",
    warning: "bg-warning-container text-warning",
    info: "bg-info-container text-info",
    neutral: "bg-muted text-muted-foreground"
  }.freeze

  # The hairline that holds a bordered pill's edge, in the same tone.
  HAIRLINES = {
    danger: "border-danger/20",
    success: "border-success/20",
    warning: "border-warning/20",
    info: "border-info/20",
    neutral: "border-border"
  }.freeze

  # A tone's ground, ink and hairline, for a bordered pill.
  BORDERED = FILLS.to_h { |tone, fill| [tone, "#{fill} #{HAIRLINES.fetch(tone)}"] }.freeze
end
