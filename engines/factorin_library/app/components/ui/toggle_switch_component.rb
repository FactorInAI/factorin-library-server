# frozen_string_literal: true

# A self-contained on/off switch. One component for every such switch, so a
# person learns the shape once: a switch says "this is set, and you can set it
# the other way", where a checkbox says "this is a box, tick it".
#
# Three ways of being drawn, and exactly one of them applies:
#
# * +url:+ — throwing it PATCHes that address, and the page comes back with the
#   setting the other way round. For something that happens now. It is a link
#   rather than a one-field form because half the places a switch belongs are
#   already inside a form, and a nested <form> is dropped by the browser
#   without a word.
#
# * +form:+ and +field:+ — it is a real checkbox in the form it sits in, saved
#   when that form is. A styled HTML checkbox is the honest control there: the
#   browser owns the state, the name and value post the way every other field
#   does, and the switch paints from `:checked` in CSS, so it moves under the
#   finger rather than after a round trip.
#
# * +disabled: true+ — it shows a setting it does not change: one set
#   elsewhere (an Edit form), or one this place cannot offer.
#
# To the person throwing it the first two are the same object, which is the
# point.
#
# Optional `details` slot renders after the switch, e.g. an info popover.
#
# A blank +label:+ draws no words beside the switch, for a row whose own
# title already names what it turns on and off; +aria_label:+ then says it.
class Ui::ToggleSwitchComponent < FactorinLibrary::Component
  renders_one :details

  TRACK = "relative inline-flex h-6 w-11 flex-shrink-0 cursor-pointer rounded-full " \
          "border-2 border-transparent no-underline transition-colors duration-200 ease-in-out"

  KNOB = "pointer-events-none inline-block h-5 w-5 transform rounded-full bg-card " \
         "ring-0 transition duration-200 ease-in-out"

  # Ink on, a mid gray off, in either theme. A disabled switch is drawn the
  # same, and says it cannot be changed here on hover (its title).
  OFF = "bg-muted-foreground/50"

  def initialize(checked:, label:, url: nil, form: nil, field: nil, param: nil,
    title: nil, aria_label: nil, confirm: nil, disabled: false)
    if [url.present?, form.present? && field.present?, disabled].count(true) != 1
      raise ArgumentError, "Ui::ToggleSwitchComponent takes one of url:, form: with field:, or disabled: true"
    end

    @checked = checked ? true : false
    @label = label
    @url = url
    @form = form
    @field = field
    @param = param
    @title = title
    @aria_label = aria_label || I18n.t("factorin_library.ui.toggle_switch.aria_label", label: label.to_s.downcase)
    @confirm = confirm
    @disabled = disabled
  end

  attr_reader :url, :form, :field, :param, :label, :title, :aria_label, :confirm

  def checked? = @checked

  def field? = form.present?

  def disabled? = @disabled

  # The value the switch is asking for, which is the one it is not showing.
  # Endpoints that are themselves a toggle need no param and get none.
  def toggle_url
    return url if param.blank?

    "#{url}#{url.include?("?") ? "&" : "?"}#{param}=#{!checked?}"
  end

  def link_data = {turbo_method: :patch, turbo_confirm: confirm}.compact

  def checkbox_options
    {class: "sr-only peer", role: "switch", checked: checked?, "aria-label": aria_label}
  end

  # A field's paint follows the checkbox so the switch answers the click
  # itself; a link's follows the state the server last sent.
  def track_classes
    if disabled?
      "#{TRACK.sub("cursor-pointer", "cursor-not-allowed")} #{checked? ? "bg-primary" : OFF}"
    elsif field?
      "#{TRACK} #{OFF} has-[:checked]:bg-primary has-[:focus-visible]:ring-2 " \
        "has-[:focus-visible]:ring-primary has-[:focus-visible]:ring-offset-2 " \
        "has-[:focus-visible]:ring-offset-background"
    else
      "#{TRACK} focus:outline-none focus:ring-2 focus:ring-primary focus:ring-offset-2 " \
        "focus:ring-offset-background #{checked? ? "bg-primary" : OFF}"
    end
  end

  def knob_classes
    if field?
      "#{KNOB} translate-x-0 peer-checked:translate-x-5 "
    else
      "#{KNOB} #{checked? ? "translate-x-5" : "translate-x-0"}"
    end
  end

  def label_classes = "text-label-md font-medium text-foreground"
end
