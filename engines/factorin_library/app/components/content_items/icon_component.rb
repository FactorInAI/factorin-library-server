# frozen_string_literal: true

# The one icon a file wears, wherever that file is drawn: the tree, the path
# bar, a kind's listing and the library's own page.
#
# Its answers, in the order they matter:
#
#   marker       the file changed and is waiting on somebody to say yes
#                (ContentItem#ai_status), or whatever a host marks on it
#   folder       a place rather than a file: graphite, or the kind blue when
#                the folder is a skill
#   kind sprite  the file at rest, wearing its kind's blue icon
#   extension    nothing to say about kind (a skill's support file), so the
#                file is what its extension says
#
# One component so the tree and the path bar draw a file the same way: drawn
# two ways, a note changed a moment ago would look untouched on its own page
# beside a tree row saying otherwise.
#
# A host marks a file through the :content_items_icon_component hook: a
# module prepended here, answering #marker and #marker_icon (calling super for the core's),
# and reading the file from #item and #kind.
class ContentItems::IconComponent < FactorinLibrary::Component
  # Each fragment is a whole class string on purpose: Tailwind scans .rb files
  # for literal classes, so building one by interpolating a color name would
  # make it invisible to the scanner and drop it from the stylesheet. Composing
  # these fragments is safe; composing their contents is not.
  #
  # Every one of them is drawn at the icon size (Ui::IconComponent's
  # --icon-size), in ems of the row's text, and none sets a text size of its
  # own, so a file's page, a file type, a folder, a bare mark and the spinner
  # fill the same box. On Phosphor's 256-wide
  # canvas the page spans x 40-216 and a marker's badge sits in its bottom
  # right inside the same box, out to x 252, so a badge, when it comes, paints
  # into room the box already had: the row does not move.
  #
  # The page wears the kind's blue; a badge takes its tone through
  # --icon-primary (the composites' README in the engine's vendor/phosphor).
  PAGE = "text-info"
  GREEN_BADGE = "[--icon-primary:var(--color-success)]"
  RED_BADGE = "[--icon-primary:var(--color-danger)]"

  # A page with a badge says the file changed and is waiting on you.
  MARKER_ICONS = {
    unaccepted: {name: :file_check, class: "#{PAGE} #{GREEN_BADGE}"}
  }.freeze

  # A file at rest wears its page, in the box every marker uses, so the row
  # does not jump when one appears.
  REST_ICON_CLASSES = PAGE

  # kind is a ContentItem kind or nil. nil is not an error: a skill's support
  # file has no kind, and neither does an attachment as far as this is
  # concerned: its identity *is* its file type, so it keeps the extension icon
  # (ContentKind gives it no sprite).
  # item: the file this icon stands for, the record or its index row, where
  # there is one: what a host reads to mark it.
  # folder: this is a place rather than a file. A folder has no extension to
  # fall back on, and the generic file glyph would say the wrong thing about
  # a page that is a folder's. With kind "skill" (Folder#kind) the folder
  # wears the kind blue every content item's icon wears, because a skill is a
  # folder that is also a thing you open and run; any other folder is graphite.
  # mono: this file is the library's, so it wears no extension hue. The caller
  # says so because the kind cannot: a skill's support file arrives with kind
  # nil, as a file from outside the library would.
  def initialize(filename:, kind: nil, item: nil, ai_status: nil, folder: false, mono: false)
    @filename = filename
    @kind = kind
    @item = item
    @ai_status = ai_status
    @folder = folder
    @mono = mono
  end

  # The icon for a row of a kind's index table (NoteIndex, SkillIndex, …),
  # which is what the library's page and a kind's listing draw their rows
  # from. Not every index carries every column, so the row is asked rather
  # than assumed. A skill's row stands for a folder.
  def self.for_index(row, kind:)
    kind = kind.to_s
    new(
      filename: row.name, kind: kind, folder: kind == "skill", item: row,
      ai_status: row.ai_status
    )
  end

  attr_reader :filename, :kind, :item, :ai_status

  def folder? = @folder

  def skill_folder? = folder? && kind == "skill"

  def folder_classes
    skill_folder? ? "text-info" : "text-disabled-foreground"
  end

  def folder_icon = Ui::IconComponent.new(:folder, class: folder_classes)

  def rest_icon = Ui::IconComponent.new(sprite_icon, class: REST_ICON_CLASSES)

  # An attachment is always library-side, so it need not be told.
  def mono? = @mono || kind == "attachment"

  # A changed file waiting on somebody to say yes is the only state that asks
  # for anything, so it is the one the core marks. Nil is the rest state.
  def marker
    :unaccepted if ai_status == "unaccepted"
  end

  def marker_icon
    icon = MARKER_ICONS[marker] or return nil

    Ui::IconComponent.new(icon[:name], class: icon[:class])
  end

  def sprite_icon = kind && ContentItem.sprite_icon_for(kind)

  ActiveSupport.run_load_hooks(:content_items_icon_component, self)
end
