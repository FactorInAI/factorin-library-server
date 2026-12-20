# frozen_string_literal: true

# An event in the library's activity feed (LibraryEvent): what was archived,
# brought back, synced, moved or renamed, through what, who did it, and when.
#
# A move or a rename names the path it had only to a reader whose role reaches
# the whole library (`whole:`): a member reaching it through a grant may not
# reach where it came from, and reads its path now.
#
# A host says more about who did it (`attribution`, drawn where the person's
# name goes, which then moves beside it) from a module prepended through the
# :activity_event_row_component load hook, reading #event.
class Activity::EventRowComponent < FactorinLibrary::Component
  renders_one :attribution

  # Each an act, so each drawn as a line (vendor/phosphor/GLYPHS); a move
  # wears the options menu's Move.
  ICONS = {"archived" => :archive, "restored" => :arrow_counter_clockwise, "synced" => :arrows_clockwise,
           "moved" => :arrows_left_right, "renamed" => :pencil_simple}.freeze

  def initialize(event:, whole: false)
    @event = event
    @whole = whole
  end

  attr_reader :event

  def at = event.created_at

  def icon = ICONS.fetch(event.action)

  def headline
    verb = t("factorin_library.activity.actions.#{event.action}")
    return t("factorin_library.activity.headline_html", verb: verb, subject: subject) unless event.path_change? && @whole

    t("factorin_library.activity.path_change_html", verb: verb, from: tag.span(event.from_path),
      subject: render(Activity::SubjectComponent.new(record: event.subject, label: event.to_path)))
  end

  def subject = render(Activity::SubjectComponent.new(record: event.subject))

  ActiveSupport.run_load_hooks(:activity_event_row_component, self)
end
