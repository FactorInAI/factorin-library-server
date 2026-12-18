# frozen_string_literal: true

# A message that floats over the page and goes away: a flash after a
# redirect, or a stream's answer to a write. Drawn into the #toasts region
# (factorin_library/_flash), which keeps it above any open dialog.
#
#   Ui::ToastComponent.new(message: "Saved", type: :notice)
#   Ui::ToastComponent.new(title: "Not saved", description: "...", type: :alert,
#     link: {text: "Open settings", url: "/settings", dialog: "settings:open"})
#
# `type` sets the title, icon and how long it stays when nothing else does:
# an error stays until it is dismissed, a notice for a few seconds.
# `link` is a button below the text; with `dialog:` it names a window event
# whose dialog it opens instead of navigating (the dialog-opener controller),
# and the URL is where the click goes when no dialog answers.
class Ui::ToastComponent < FactorinLibrary::Component
  # `title` is the locale key of the title a type takes when it is given none.
  TYPES = {
    notice: {title: "factorin_library.ui.toast.titles.notice", icon: :check_circle, dismiss_after: 2000},
    alert: {title: "factorin_library.ui.toast.titles.alert", icon: :warning_circle, dismiss_after: nil},
    info: {title: "factorin_library.ui.toast.titles.info", icon: :info, dismiss_after: 3000}
  }.freeze

  ALIASES = {success: :notice, error: :alert}.freeze

  # A toast from a hash-valued flash entry: {title:, description:,
  # icon_name:, dismiss_after:, link:}, string or symbol keys.
  def self.from_flash(hash)
    options = hash.to_h.deep_symbolize_keys
    type = (options[:icon_name] == :alert || options[:icon_name] == "alert") ? :alert : :info
    new(title: options[:title], description: options[:description], type: type,
      dismiss_after: options.fetch(:dismiss_after, :default), dismissable: options.fetch(:dismissable, true),
      link: options[:link])
  end

  def initialize(message: nil, title: nil, description: nil, type: :notice, dismiss_after: :default, dismissable: true, link: nil)
    type = ALIASES.fetch(type.to_sym, type.to_sym)
    @type = TYPES.key?(type) ? type : :info
    @title = title.presence || I18n.t(TYPES.dig(@type, :title))
    @description = description.presence || message
    @dismiss_after = (dismiss_after == :default) ? TYPES.dig(@type, :dismiss_after) : dismiss_after
    @dismissable = dismissable
    @link = link.to_h.symbolize_keys if link.is_a?(Hash)
  end

  attr_reader :title, :description, :dismiss_after

  def dismissable? = !!@dismissable

  def icon_name = TYPES.dig(@type, :icon)

  def icon_classes = (@type == :alert) ? "text-danger" : "text-success"

  def link_text = @link&.dig(:text)

  def link_url = @link&.dig(:url)

  def link_data
    data = {turbo: false}
    if (event = @link[:dialog])
      data.merge!(controller: "dialog-opener", dialog_opener_event_value: event, action: "dialog-opener#open")
    end
    data
  end

  def link? = link_text.present? && link_url.present?
end
