# frozen_string_literal: true

# The small word beside a thing that says what it is when that is not obvious —
# "Prompt" on a prompt, "Skill" on a skill folder.
#
# A word rather than a glyph on purpose. An icon has to be learned before it
# means anything, and a picture on every row quietly argues that these are
# special objects, when the promise is that they are files you could open in
# any editor. A small word says the one thing that is not obvious and leaves
# the rest looking like what it is.
#
# It is drawn from Ui::Pill, with no border: `Ui::Pill::TYPE` is what keeps it
# out of the casing of the headings and subhead labels it sits beside, and a
# badge that inherits that casing reads as shouting a word nobody shouted.
class Ui::KindBadgeComponent < FactorinLibrary::Component
  # kind    — what a thing is, among the things the library holds. It wears
  #           `info`, the app's blue: the blue that names a kind is the one
  #           you see everywhere else. What a
  #           thing comes with is one of its kinds too, and wears the same.
  # neutral — where a thing came from, rather than what it is. It sits beside a
  #           kind badge without competing with it, because provenance is the
  #           second thing you want to know and never the first.
  # success — the one that is chosen among its kind. The same green
  #           Ui::StatusBadgeComponent gives such a thing in a list. Two green
  #           words can land on one row; the words are what tell them apart,
  #           and neither is an alarm.
  TONES = {
    kind: Ui::Pill::FILLS[:info],
    neutral: Ui::Pill::FILLS[:neutral],
    success: Ui::Pill::FILLS[:success]
  }.freeze

  # How much room the badge takes, which is a question about what it sits
  # beside rather than about the badge.
  #
  # :annotation (default) — a small marker next to running text or a label. It
  #   fixes its own 10px so it stays small beside a heading many times its size,
  #   and carries its own leading margin because the callers that use it butt it
  #   straight against the word before ("Folder<badge>") or sit inside a flex
  #   container, where a whitespace-only text node is dropped and cannot space
  #   anything.
  #
  # :inherit — the badge is part of the phrase, at the phrase's own size, in a
  #   context that supplies its own spacing. Rounder and roomier because it is
  #   being read rather than glanced at. No margin: an ordinary space in the
  #   markup already separates it, and a margin on top of that reads as a gap.
  SIZES = {
    annotation: "ms-1.5 rounded-sm px-1 py-px text-label-sm",
    inherit: "rounded-md ps-1.5 pe-2 py-px"
  }.freeze

  def initialize(label:, tone: :kind, size: :annotation)
    @label = label
    @tone = tone.to_sym
    @size = size.to_sym
  end

  attr_reader :label

  def render? = label.present?

  # No leading of its own, and that is the whole of the alignment story. A badge
  # annotates a word beside it, and a leading of its own (`leading-tight`'s 15px
  # line box beside the 14.4px one `label-sm` sets on a tab) sets its glyphs
  # 0.70px below the word's, which at a filled background is visible. Inheriting
  # the leading puts both runs on the same line; changing the badge's own BOX
  # does not.
  def badge_classes
    "inline-block shrink-0 #{Ui::Pill::TYPE} " \
      "#{SIZES.fetch(@size, SIZES[:annotation])} #{TONES.fetch(@tone, TONES[:kind])}"
  end
end
