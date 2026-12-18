# frozen_string_literal: true

# The two ways of looking at a file, shown as both of them.
#
# Both states are on screen and the current one is filled in, rather than a
# single link labeled with wherever you are not, which asks the person to work
# out which state they are in from the name of the other one.
#
# It belongs to the viewer rather than to whatever page is showing the viewer:
# preview-vs-source is a fact about how the bytes are being drawn, so
# Files::ViewerComponent builds it, and it goes in whichever path bar is
# drawn — the viewer's own, or the host page's when the viewer has none.
class Files::ViewModeToggleComponent < FactorinLibrary::Component
  def initialize(mode:, view_url:, preview_url:)
    @mode = mode.to_sym
    @view_url = view_url
    @preview_url = preview_url
  end

  attr_reader :mode, :view_url, :preview_url

  # Nothing to toggle unless there are genuinely two ways to look at this file.
  # A PNG has no source to read and a .py has no rendering that differs from it,
  # and for those the viewer passes one of these as nil.
  def render? = view_url.present? && preview_url.present?

  def segments
    [
      [t("factorin_library.files.view_mode.preview"), preview_url, mode == :preview],
      [t("factorin_library.files.view_mode.source"), view_url, mode == :view]
    ]
  end

  # A segmented control, so it wears the one the app has (the engine's `components/tabs.css`)
  # and marks its current half the way every other selected thing is marked:
  # stone ground, `foreground` ink, a `foreground` rule along the bottom edge.
  # Not solid ink on the current half: that is the cartouche —
  # reserved for identity, and the loudest selected state in a product whose
  # selection is otherwise stone.
  #
  # no-underline against the app-wide `a { text-decoration: underline }` in
  # base.css: these read as the two halves of one control, not as links.
  # The padding utilities outrank the component class: the group takes its
  # height from `.btn-sm` (the template), and each half fills it, so the
  # control lines up with the Edit and Download buttons beside it.
  def segment_classes(active)
    base = "segmented-tab h-full px-3 py-0 no-underline transition-colors"
    active ? "#{base} is-selected" : base
  end
end
