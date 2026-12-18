# frozen_string_literal: true

# The path bar's icon for a content item, in a wrapper with an id of its own
# (Pages::PathBarComponent.icon_dom_id) so a host can replace it on the page
# when something it marks on the icon changes. `display: contents` keeps the
# wrapper out of the bar's layout.
class Pages::PathBarIconComponent < FactorinLibrary::Component
  def initialize(item:, icon:)
    @item = item
    @icon = icon
  end

  def call
    tag.span(render(@icon), id: Pages::PathBarComponent.icon_dom_id(@item), class: "contents")
  end
end
