# frozen_string_literal: true

# The strip across the top of a page of anything the library holds: the
# thing's icon and path, its size, a host's badges, and the page's actions.
#
# item: what the page is about, a content item or a folder, where there is
# one. A content item is what lets the bar draw the icon the tree draws: the
# kind's blue icon, and the mark a file waiting to be accepted carries.
# Without one the bar shows the extension icon.
# mono: this file is the library's, so its icon wears no extension hue.
# See ContentItems::IconComponent; an attachment answers for itself.
# kind: for a folder, its Folder#kind ("skill" turns the folder blue); a
# content item's kind is read off the item instead.
#
# A host adds badges after the path (`badges`) from a module prepended through
# the :pages_path_bar_component load hook, reading #item and #library.
#
# The bar deliberately says nothing about read-only. A mirrored page already
# answers that twice over (the options menu has nothing to offer and says
# why, and no Edit button is drawn) so a third badge in the chrome would be
# the same sentence a third time.
class Pages::PathBarComponent < FactorinLibrary::Component
  renders_one :actions
  renders_many :badges

  def initialize(file_path:, file_size: nil, item: nil, folder: false, mono: false, kind: nil)
    @file_path = file_path
    @file_size = file_size
    @item = item
    @folder = folder
    @mono = mono
    @kind = kind
  end

  attr_reader :item

  # The library the page's thing is in.
  def library = item&.library

  def icon
    self.class.icon_for(file_path: @file_path, item: content_item, kind: @kind, folder: @folder, mono: @mono)
  end

  # The bar's icon, drawn the same way here and wherever a host redraws it on
  # the page by #icon_dom_id.
  def self.icon_for(file_path:, item: nil, kind: nil, folder: false, mono: false)
    ContentItems::IconComponent.new(
      filename: file_path, kind: item&.kind || kind, folder: folder,
      item: item, ai_status: item&.ai_status, mono: mono
    )
  end

  def self.icon_dom_id(item) = "path_bar_icon_#{item.id}"

  def actions?
    actions.present?
  end

  # A saved content item, whose icon sits in a wrapper with an id of its own
  # (Pages::PathBarIconComponent) so a host can redraw it in place.
  def icon_item = (content_item if content_item&.persisted?)

  private

  def content_item = (@item if @item.is_a?(ContentItem))

  ActiveSupport.run_load_hooks(:pages_path_bar_component, self)
end
