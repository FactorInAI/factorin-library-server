# frozen_string_literal: true

class Ui::AlertComponent < FactorinLibrary::Component
  # Alerts state a fact. Something that needs a way forward beyond the fact is
  # a component of its own, not a variant here.
  # The ground, the ink and the hairline that holds the edge — a container color
  # is a wash, and a wash marks a region without bounding it, which is why the
  # pill carries a hairline too.
  # Ui::Pill's tones, bordered: an alert's variant is the tone of the same name.
  VARIANT_CONTAINERS = {
    error: "#{Ui::Pill::FILLS[:danger]} border #{Ui::Pill::HAIRLINES[:danger]}",
    warning: "#{Ui::Pill::FILLS[:warning]} border #{Ui::Pill::HAIRLINES[:warning]}",
    info: "#{Ui::Pill::FILLS[:info]} border #{Ui::Pill::HAIRLINES[:info]}",
    success: "#{Ui::Pill::FILLS[:success]} border #{Ui::Pill::HAIRLINES[:success]}",
    neutral: "#{Ui::Pill::FILLS[:neutral]} border #{Ui::Pill::HAIRLINES[:neutral]}"
  }.freeze

  # An alert has a ground of its own, so on a plate it opts out of the halo of
  # paper the plate casts behind type. A sign-in form standing on a plate is
  # the case.
  NO_HALO = "no-halo"

  VARIANT_ICONS = {
    error: :warning_circle,
    warning: :warning,
    info: :info,
    success: :check_circle,
    neutral: :info
  }.freeze

  # Usage:
  #   Single message:  Ui::AlertComponent.new(message: "Something went wrong")
  #   Model errors:    Ui::AlertComponent.new(errors: form.object.errors)
  #   Custom variant:  Ui::AlertComponent.new(variant: :warning, message: "Heads up")
  #   Its own icon:    Ui::AlertComponent.new(variant: :neutral, icon: :hourglass, message: "Waiting")
  #
  # icon: a caller whose fact has a mark of its own (a state drawn the same
  # way elsewhere) names it; otherwise the variant's.
  def initialize(variant: :error, title: nil, message: nil, errors: nil, icon: nil)
    @variant = variant.to_sym
    @icon = icon
    @title = title
    @message = message
    @errors = errors
  end

  def render?
    @message.present? || @errors&.any?
  end

  def messages
    return [@message] if @message.present?

    @errors.full_messages
  end

  def container_classes
    "#{VARIANT_CONTAINERS[@variant]} #{NO_HALO}"
  end

  def icon_name
    @icon || VARIANT_ICONS.fetch(@variant, VARIANT_ICONS[:error])
  end
end
