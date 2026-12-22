# frozen_string_literal: true

# The Options menu on the page of anything the library holds: one button, and
# a panel of the things a kind offers. "Copy markdown", a download (a skill
# downloads its zip bundle; an attachment its own bytes, with "View in
# browser" beside it for the same bytes inline; other kinds a .md file, and a
# prompt that requires skills a ZIP of it with them as well), Print, the
# conversions available to it, a folder's restore to a point in time, and
# Delete.
#
# Folders are here too, plain ones included. A folder is a thing you can turn
# into a skill, and that belongs on its own page rather than only inside its
# edit form.
#
# So is the library itself, on its own page (kind :library): its ZIP export
# is the download, and Visualize opens its plate (`visualize_url`).
#
# A host adds rows of its own from a module prepended through the
# :pages_options_menu_component load hook, reading #item, #user and
# #editable?: a conversion beside the menu's own (`extra_conversions`), and
# anything else after Delete (`extra_rows`). A row uses ROW_CLASSES or ROW_LINK_CLASSES and
# ROW_ICON_CLASSES, and a row that PATCHes the item's update_url without
# leaving the page acts through the menu's `select` action.
#
# Usage:
#   <%= render Pages::OptionsMenuComponent.new(
#     facade: facade,
#     kind: :note,
#     update_url: note_path(facade),
#     download_url: library_path(facade, mode: :download)
#   ) %>
class Pages::OptionsMenuComponent < FactorinLibrary::Component
  renders_many :extra_conversions
  renders_many :extra_rows

  def initialize(
    facade:,
    kind:,
    update_url:,
    download_url: nil,
    download_label: nil,
    bundle_download_url: nil,
    view_url: nil,
    print_url: nil,
    annotatable: nil,
    delete_url: nil,
    restore_url: nil,
    visualize_url: nil,
    archivable: true,
    editable: nil,
    user: nil
  )
    @facade = facade
    @kind = kind.to_sym
    @update_url = update_url
    @download_url = download_url
    @download_label = download_label || I18n.t("factorin_library.pages.options_menu.download_md")
    @bundle_download_url = bundle_download_url
    @view_url = view_url
    @print_url = print_url
    @annotatable = annotatable
    @delete_url = delete_url
    @restore_url = restore_url
    @visualize_url = visualize_url
    @archivable = archivable
    @editable = editable
    @user = user
  end

  attr_reader :facade, :kind, :update_url, :download_url, :download_label,
    :bundle_download_url, :view_url, :print_url, :delete_url, :user

  # Where a folder is put back to a point in time (Folders::RestorePageComponent),
  # given only where the viewer may do it.
  attr_reader :restore_url

  # Where the library is drawn as one picture (LibraryVisualization::PageComponent),
  # given only on the library's own menu, for a member whose role reaches all
  # of it.
  attr_reader :visualize_url

  # What the menu is for: a content item's facade, a skill, a folder or the
  # library.
  def item = facade

  # Whether the menu offers its writes.
  def editable? = !read_only?

  # Mirrored content, asked of the thing itself (Folder#read_only?,
  # ContentItem#read_only?, delegated by Skill). This is the one gate for every
  # write the menu offers — conversion, delete — so a
  # read-only thing keeps only the rows that read it: copy its markdown, or
  # download it. The services refuse the same writes (MirrorReadOnly); this keeps the menu from
  # offering what they would refuse.
  def read_only?
    return true if @editable == false
    return !!facade.read_only? if facade.respond_to?(:read_only?)

    !!content_item&.read_only?
  end

  # "Delete" is archive everywhere a person can reach it (see ContentItem): the
  # row leaves the tree and its history stays. The same DELETE the file
  # browser's context menu sends, offered on the thing's own page as well.
  #
  # A mirror's own root is removable whatever its row says
  # (Folder#removable_locally?): deleting it is how a mirror is removed. The
  # role comes first either way: an Editor edits and does not remove
  # (`archivable`, ContentAccessControl#viewer_archivable).
  def show_delete? = @archivable && delete_url.present? && (!read_only? || mirror_root?)

  def mirror_root?
    folder = facade.is_a?(Skill) ? facade.folder : facade
    folder.respond_to?(:mirror?) && folder.mirror?
  end

  def delete_confirm
    if kind == :folder
      I18n.t("factorin_library.pages.options_menu.confirm_delete_folder")
    else
      I18n.t("factorin_library.pages.options_menu.confirm_delete", kind: kind)
    end
  end

  # Whether the viewer may change what is the library's rather than the
  # repository's on a row whose bytes are read-only: its metadata
  # (ContentAccess#annotatable?). Such a row has real options, so the button
  # does not say Read-only. Follows the mirror rule when not given.
  def annotatable? = @annotatable.nil? ? !read_only? : !!@annotatable

  # Whether "Copy markdown" is offered: not for what has no markdown of its
  # own (see #markdown_source).
  def copies_markdown? = !%i[skill attachment folder library].include?(kind)

  # Markdown source for the "Copy markdown" CTA — same serialization as the
  # .md download endpoints (user frontmatter + body).
  # A folder has no markdown of its own, and neither has an attachment or the
  # library — see #copies_markdown?.
  def markdown_source
    # A skill is a folder with no payload of its own: its markdown is the
    # SKILL.md manifest verbatim, frontmatter and all, which is also where its
    # license lives. An attachment's bytes are not markdown by definition —
    # binary ones are not even guaranteed valid UTF-8 — so it skips the CTA
    # entirely rather than mislabeling a file as markdown (see
    # #copies_markdown?). Everything else re-renders frontmatter
    # around its body.
    return facade.skill_md_content if facade.is_a?(Skill)
    return "" unless copies_markdown?

    ContentItem::Frontmatter.render(
      user_frontmatter: facade.payload.fetch("user_frontmatter", {}),
      body: facade.body.to_s
    )
  end

  # Every Convert lives here, in one menu, so there is one place to look. What
  # is offered follows from where the file sits:
  #
  #   Prompt   a note outside a skill — the note/prompt swap
  #   Note     a prompt — the same swap back
  #   Skill    a SKILL.md whose folder is not a skill yet, and is not inside one
  #   Folder   a SKILL.md inside a skill — the manifest turns its skill back
  #
  # Skill and Folder act on the *enclosing folder*, which is why both hang off
  # SKILL.md: the manifest is what makes a folder a skill, so it is where you
  # change that in either direction.
  # One menu row looks like every other menu row. Named here rather than
  # repeated in the template so a change lands once, and so Tailwind still
  # sees the literal strings when it scans .rb files.
  ROW_CLASSES = "group cursor-pointer p-4 text-body-md text-foreground " \
                 "select-none hover:bg-info-container"

  # The rows that are <a> rather than <div>.
  ROW_LINK_CLASSES = "block #{ROW_CLASSES} no-underline"

  # The tokens carry both themes, so the hover needs no dark: variant.
  ROW_ICON_CLASSES = "text-disabled-foreground group-hover:text-muted-foreground"

  def convert_options
    @convert_options ||= read_only? ? [] : (content_item_conversions + folder_conversions)
  end

  def aria_label = I18n.t("factorin_library.pages.options_menu.aria_label", kind: kind)

  private

  def content_item = @content_item ||= (facade.respond_to?(:item) ? facade.item : nil)

  def routes = Rails.application.routes.url_helpers

  # What a folder *is* — skill or not — asked of the folder. A skill offers the
  # way back; a plain folder offers the way in, but only when it can take it: a
  # folder with no SKILL.md at its root, or one already inside a skill, simply
  # does not show the row. The reason it cannot is not worth a paragraph on the
  # page — offering nothing says the same thing more quietly.
  def folder_conversions
    return [{label: I18n.t("factorin_library.pages.options_menu.convert_to_folder"), path: convert_path(facade.folder, "folder")}] if facade.is_a?(Skill)
    return [] unless facade.is_a?(Folder) && FolderManager.convertible_to_skill?(facade)

    [{label: I18n.t("factorin_library.pages.options_menu.convert_to_skill"), path: convert_path(facade, "skill")}]
  end

  def convert_path(folder, target)
    routes.library_convert_folder_path(folder.library.slug, id: folder.id, kind: target)
  end

  def content_item_conversions
    item = content_item
    return [] unless item
    # A note inside a skill is the skill's, not a prompt in waiting.
    return [] if item.kind == "note" && item.folder&.in_skill?

    ContentItemConverter.target_kinds_for(item).map do |target|
      {
        label: I18n.t("factorin_library.pages.options_menu.convert_to", kind: ContentItem.kind_label(target).downcase),
        # Converting does not move the thing, so it posts to the address the
        # thing already has — and lands back on it afterwards.
        path: LibraryPathBuilder.page_path(facade.path, library: item.library,
          mode: :convert, kind: target)
      }
    end
  end

  ActiveSupport.run_load_hooks(:pages_options_menu_component, self)
end
