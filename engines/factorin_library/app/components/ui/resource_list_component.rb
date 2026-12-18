# frozen_string_literal: true

# Uniform browsable list of things (notes, prompts, skills, attachments…),
# on the library page and each kind's own index.
#
# Rows are plain hashes so any record type can feed the list:
#   { title:, path:, description: nil, updated_at: nil, timestamp_label: nil,
#     read_only: false, badges: [], emblem: nil }
#
# emblem: is a renderable — the content icon for an item or a skill — drawn at
# the head of the row, before the title. A row that has none is flush with
# the rows around it rather than indented past an empty slot, because a list
# where only some rows carry a mark reads better without the gutter.
#
# timestamp_label overrides the "Updated" prefix on the relative timestamp
# (e.g. "Active" where the date is the last activity rather than an edit).
#
# Each row renders with a consistent shape, and the whole row is the link: the
# title with an "updated … ago" timestamp and badges alongside it, and an
# optional description below. read_only: true is mirrored library content
# (Folder#read_only?), and draws Ui::StatusBadgeComponent's Read-only.
# badges: is whatever else the caller has to say about the row, each a
# renderable drawn in order after Read-only — a status badge, most often. The
# list knows none of them: the caller that builds the rows chooses them
# (LibraryIndexRows for the library's own records).
#
# With filterable: true, renders a find-as-you-type input backed by
# resource_list_controller.js that matches on title + description client-side.
# The toolbar it sits in, with the page's one action beside it (`action`), is
# Ui::IndexComponent's.
class Ui::ResourceListComponent < FactorinLibrary::Component
  renders_one :action

  def initialize(items:, filterable: false, filter_placeholder: I18n.t("factorin_library.ui.resource_list.filter_placeholder"),
    empty_message: I18n.t("factorin_library.ui.nothing_here_yet"))
    @items = items
    @filterable = filterable
    @filter_placeholder = filter_placeholder
    @empty_message = empty_message
  end

  attr_reader :items, :filterable, :filter_placeholder, :empty_message

  def filter_text_for(item)
    [item[:title], item[:description]].compact.join(" ").downcase
  end

  def badges_for(item) = Array(item[:badges]).compact
end
