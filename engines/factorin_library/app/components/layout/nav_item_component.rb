# frozen_string_literal: true

# One link in the header's line of library links (Layout::HeaderComponent):
# the engine's own, Library and People, and those a host adds through the
# header's nav_items slot. The header lights the one item that claims the
# request most specifically (#match_length), across all of them.
class Layout::NavItemComponent < FactorinLibrary::Component
  BASE_CLASSES = "no-underline rounded-sm px-3 pt-1 pb-1.5 text-body-md font-medium cursor-pointer"
  CLASSES = "#{BASE_CLASSES} text-muted-foreground hover:bg-muted hover:text-foreground"
  # The current item wears `.is-selected`: the same mark the tabs and the
  # file browser use.
  CURRENT_CLASSES = "#{BASE_CLASSES} is-selected"

  # `starts_with`: the paths under which the item is still the one you are
  # on, besides its own.
  def initialize(label:, path:, starts_with: nil)
    @label = label
    @path = path
    @starts_with = Array(starts_with)
  end

  attr_reader :label, :path, :starts_with
  attr_writer :current

  def current? = !!@current

  # How specifically this item claims `request_path`: its own path's length
  # for its own page, else the longest prefix it claims, matched by segment
  # ("/acme-corp" is not under "/acme"). Zero claims nothing.
  def match_length(request_path)
    return path.length if request_path == path

    @starts_with.select { |prefix| request_path == prefix || request_path.start_with?("#{prefix}/") }.map(&:length).max.to_i
  end

  def call
    link_to label, path, class: current? ? CURRENT_CLASSES : CLASSES, aria: {current: ("page" if current?)}
  end
end
