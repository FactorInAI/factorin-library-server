# frozen_string_literal: true

# A word on a bordered pill that says what state a thing is in, or what it is
# to the person looking: a member's role, a mirrored folder's Read-only, a
# schema's type.
#
# A caller names the badge one of two ways. A `tone:` (one of Ui::Pill's five)
# with a `label:` draws any word in any tone, and a host that badges states of
# its own keeps their tones in a table of its own and passes them here. A
# `status:` names one of the library's own, in STATUSES, and the word comes
# from LABELS or the status itself; `label:` still overrides it, as for a
# role whose word is the locale's.
class Ui::StatusBadgeComponent < FactorinLibrary::Component
  # Variants should be discoverable. They are data, not control flow. So:
  SIZES = {
    xs: "px-1.5 py-px text-label-sm",
    sm: "px-2 py-0.5 text-body-sm",
    md: "px-3 py-1 text-body-md",
    lg: "px-4 py-2 text-body-lg"
  }.freeze

  # Each tone's ground, ink and hairline (Ui::Pill, which says what each tone
  # is for).
  TONES = Ui::Pill::BORDERED

  # The library's own statuses and their tones. Anything a status names that
  # is not here is neutral.
  STATUSES = {
    # Mirrored content is not yours to edit here, and says so.
    read_only: :neutral,

    # A person's rung in a library. Labels, not states, so all neutral; the
    # caller passes the word from the locale.
    custom: :neutral,
    viewer: :neutral,
    editor: :neutral,
    member: :neutral,
    admin: :neutral,

    # JSON Schema type indicators. A type is a label, not a state, and a hue
    # per type would only say in color what the word already says.
    type_string: :neutral,
    type_number: :neutral,
    type_boolean: :neutral,
    type_object: :neutral,
    type_array: :neutral
  }.freeze

  # Where humanize gets the word wrong. One label per status, so every badge
  # that says it says it the same way. Read as a hash (LABELS[:read_only],
  # LABELS.fetch(status) { ... }), each word looked up in the locale when it
  # is read, so it follows the locale of the request.
  LABELS = Object.new.tap do |labels|
    def labels.fetch(status, *default)
      case status
      when :read_only then I18n.t("factorin_library.ui.status_badge.read_only")
      else
        return yield(status) if block_given?
        return default.first unless default.empty?

        raise KeyError, "key not found: #{status.inspect}"
      end
    end

    def labels.[](status) = fetch(status, nil)
  end.freeze

  def initialize(status: nil, tone: nil, label: nil, size: :md, count: nil)
    @status = normalize_input(status)
    @tone = tone.nil? ? STATUSES.fetch(@status, :neutral) : normalize_input(tone)
    @size = normalize_input(size)
    @count = count
    @label = label # Override display text
  end

  def badge_classes
    class_names(
      Ui::Pill::SHAPE,
      Ui::Pill::TYPE,
      SIZES.fetch(@size, SIZES[:md]),
      TONES.fetch(@tone, TONES[:neutral])
    )
  end

  def display_text
    return @label if @label.present?

    text = LABELS.fetch(@status) { @status.to_s.humanize }
    @count ? t("factorin_library.ui.status_badge.counted", count: @count, label: text.pluralize(@count)) : text
  end

  private

  # A component should: 1. normalize inputs once; and 2. then assume correctness internally
  def normalize_input(input)
    input.to_s.downcase.to_sym
  end
end
