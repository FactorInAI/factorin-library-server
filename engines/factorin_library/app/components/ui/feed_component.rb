# frozen_string_literal: true

# A list of what happened, newest first: one row per record, each a
# Ui::FeedRowComponent, and a line saying so when there is nothing. A caller
# that pages its records fills `pagination` with its own navigation, drawn
# under the rows. One that loads its older records as they are reached fills
# `continuation` instead (a lazy frame, drawn straight after the rows), and
# draws each later page `bare:`, as rows alone, into the frame the page
# before it left.
#
# Usage:
#   <%= render Ui::FeedComponent.new(empty_message: "No history.") do |feed| %>
#     <% records.each do |record| %>
#       <% feed.with_row do %>
#         <%= render Ui::FeedRowComponent.new do |row| %> ... <% end %>
#       <% end %>
#     <% end %>
#     <% feed.with_pagination { pagination_nav(page) } if page.multiple_pages? %>
#   <% end %>
class Ui::FeedComponent < FactorinLibrary::Component
  renders_many :rows
  renders_one :pagination
  renders_one :continuation

  def initialize(empty_message: I18n.t("factorin_library.ui.feed.empty"), bare: false)
    @empty_message = empty_message
    @bare = bare
  end

  def bare? = @bare

  # A later page sits under the one before it, ruled off from it.
  def list_classes
    classes = "list-none divide-y divide-border overflow-hidden bg-background"
    bare? ? "#{classes} border-t border-border" : classes
  end
end
