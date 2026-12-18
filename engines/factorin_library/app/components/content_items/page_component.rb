# frozen_string_literal: true

# The page of a note, a prompt or an attachment: its path bar and actions, its
# name and properties, its body or bytes, and its tabs. Read and edit are one
# page, so a read is this with readonly: true and Edit opens the same page
# with readonly: false.
#
# A host adds to it in two places, from a module prepended through the
# :content_items_page_component load hook, reading #item (the content item,
# once saved), #facade, #kind, #user, #access and #readonly:
#
#   notices            what the host has to say about the item, drawn above
#                      its name
#   property_sections  sections among the properties (Pages::PropertySection),
#                      given the form and whether the page is read-only
#   live_updates       what keeps the page live while it is open
#                      (Pages::LiveUpdates)
#
# The tabs are Pages::TabsComponent's, which a host adds to as well.
class ContentItems::PageComponent < FactorinLibrary::Component
  include FilePreviewHelper

  renders_many :notices
  renders_many :property_sections, Pages::PropertySection
  renders_one :live_updates, Pages::LiveUpdates

  # viewer_editable: the viewer may write the item (ContentAccessControl).
  # member: the viewer's library role reaches the whole library; nil follows
  #   viewer_editable.
  # histories: the Version history tab is drawn.
  # archivable: Delete is offered (ContentAccessControl#viewer_archivable).
  # access: the viewer's ContentAccess on the item, which the tabs and a
  #   host's sections read.
  # library: the library the item is in, for one not yet saved.
  # stale: the refusal of a save over a newer version, on the edit page it
  #   comes back to (ContentItems::StaleNoticeComponent).
  def initialize(
    facade:,
    form_object:,
    kind:,
    readonly: false,
    viewer_editable: false,
    histories: true,
    member: nil,
    archivable: true,
    access: nil,
    library: nil,
    user: nil,
    main_tab_label: nil,
    file_content: nil,
    file_mode: :view,
    stale: nil
  )
    @facade = facade
    @form_object = form_object
    @kind = kind.to_sym
    @readonly = readonly
    @viewer_editable = viewer_editable
    @histories = histories
    @member = member
    @archivable = archivable
    @access = access
    @library = library
    @user = user
    @main_tab_label = main_tab_label
    @file_content = file_content
    @file_mode = file_mode
    @stale = stale
  end

  # The refusal a save over a newer version was answered with
  # (VersionGuard::Stale), on the edit page that comes back; nil otherwise.
  attr_reader :stale

  attr_reader :facade, :form_object, :kind, :readonly, :viewer_editable,
    :file_content, :file_mode, :access

  # The person looking.
  def user = @user || helpers.current_user

  # The content item behind the page, once it is saved.
  def item = (facade.item if facade&.persisted?)

  # "File" rather than the generic kind label ("Attachment") — the label a
  # picker or an admin dropdown wants is not the label a person reads on their
  # own file's first tab.
  def main_tab
    @main_tab_label || ContentItem.kind_label(kind)
  end

  def viewer_editable?
    viewer_editable || !readonly
  end

  # Whether the viewer belongs to the library. Inside a mirror a member edits
  # nothing and keeps the options menu's read-only rows (copy markdown,
  # download), so the menu asks this. nil follows viewer_editable?.
  def member? = @member.nil? ? viewer_editable? : !!@member

  # The tabs show once there is a thing for them to be about.
  def tabbed? = !!facade&.persisted?

  def histories? = @histories

  def archivable? = @archivable

  def prompt?
    kind == :prompt
  end

  def note?
    kind == :note
  end

  def attachment?
    kind == :attachment
  end

  # The item's bytes as a file: a note's or a prompt's as .md, and an
  # attachment's saved rather than shown (download=true).
  def download_url
    attachment? ? helpers.library_path(facade, mode: :download, download: true) : helpers.library_path(facade, mode: :download)
  end

  # A prompt that requires skills downloads with them too: one ZIP of the
  # prompt and each skill it requires (DependencyBundleExporter), its skill
  # paths rewritten to resolve inside the archive.
  def bundle_download_url
    return unless prompt? && facade.item.required_skills.exists?

    helpers.library_path(facade, mode: :download, bundle: 1)
  end

  # A tab of its own. An attachment's bytes inline: an HTML file runs as a
  # page, a PDF opens in the browser's reader. A note or prompt rendered as
  # prose (ContentItemActions#read).
  def view_in_browser_url
    attachment? ? helpers.view_attachment_path(facade) : helpers.library_path(facade, mode: :read)
  end

  # The same prose page, printing itself. An attachment prints from wherever
  # the browser opened it.
  def print_url
    helpers.library_path(facade, mode: :read, print: 1) unless attachment?
  end

  def is_new?
    form_object.new_record?
  end

  # The row behind this page, for the path bar's icon and a host's badges.
  def path_bar_item = item

  # "Yes, keep it." — one click, on the page that shows you the thing you are
  # keeping.
  #
  # Not the last row of a dropdown, which is two clicks and a hunt for the
  # single action an agent's write actually asks for. Offered only while that
  # write is unconfirmed, so a file nobody's agent has touched says nothing
  # about it.
  #
  # There is no Reject beside it on purpose: rejecting is rolling back, which
  # the version history already does, and which needs a *version* chosen rather
  # than a yes or no. The bar's job is to say "this is waiting on you"; the
  # history is where you decide what to keep.
  #
  def accept_path
    return nil unless item&.current_version&.awaiting_acceptance?

    LibraryPathBuilder.page_path(facade.path, library: item.library, mode: :accept)
  end

  # An attachment's bar carries its size. Notes and prompts show none: their
  # size is the byte count of prose nobody is counting.
  def path_bar_file_size
    facade.byte_size if attachment? && facade&.persisted?
  end

  def form_url
    is_new? ? helpers.scoped_collection_path(:"#{kind}s") : helpers.public_send(:"#{kind}_path", facade)
  end

  def cancel_url
    return helpers.public_send(:"#{kind}_path", facade) unless is_new?
    "javascript:history.back()"
  end

  def method
    is_new? ? :post : :patch
  end

  def cancel_turbo_data
    if cancel_url.start_with?("javascript:")
      {
        turbo: false,
        action: "click->unsaved-text#discardDraftAndBack"
      }
    else
      {
        turbo: true,
        turbo_frame: "main_content",
        action: "click->unsaved-text#discardDraft"
      }
    end
  end

  # What the Name field shows. A note is markdown by definition, so its .md is
  # the app's business — ContentItem#apply_kind_extension guarantees exactly
  # one, and nobody should have to type or read it. The path bar above still
  # shows the whole filename, because that is the file's address.
  #
  # Only an exact lowercase ".md" comes off. Stripping ".MD" as well would mean
  # writing it back as ".md" — silently renaming a file somebody named that
  # way — since the extension is only ever added in lowercase.
  def name_field_value
    form_object.name.to_s.sub(/\.md\z/, "")
  end

  # Where this file sits in the library — the same path a link to it carries.
  # Items compute it from their folder + name; unsaved items preview it from
  # the selected folder and typed name.
  def file_path
    return facade.path if facade&.persisted?

    folder = form_object.folder_id.present? ?
      facade_library&.folders&.active&.find_by(id: form_object.folder_id) : nil
    prefix = folder ? "#{folder.path}/" : ""
    # The bar shows the filename this will actually get, extension included,
    # because the person is never asked to type one.
    "#{prefix}#{ContentItem.filename_for(kind, form_object.name.presence || I18n.t("factorin_library.content_items.page.untitled"))}"
  end

  def facade_library
    facade&.library || @library || helpers.current_library
  end

  alias_method :library, :facade_library

  def title_prefix
    ContentItem.kind_label(kind)
  end

  def edit_path
    helpers.public_send(:"edit_#{kind}_path", facade)
  end

  # Under a mirror, whose source the page names.
  def in_mirror? = !!facade&.item&.in_mirror?

  # Anything under a read-only mirror is the repository's to change
  # (ContentItem#read_only?).
  def mirror_read_only? = !!facade&.item&.read_only?

  # Body is readonly when the form is in readonly mode, or when the file is
  # under a read-only mirror and the repository owns its bytes.
  def content_readonly?
    !!(readonly || mirror_read_only?)
  end

  # Every other kind is markdown, so the main panel is always the same text
  # editor. An attachment's bytes are not text by definition — readonly shows
  # the file viewer; editable is offered only for an inline (textual)
  # attachment, over the same code editor, keyed to the file's own language
  # rather than markdown.
  def main_panel(form)
    return attachment_panel(form) if attachment?

    render Ui::CodeEditorComponent.new(
      form: form,
      field_name: :body,
      textarea_id: "#{kind}_body",
      value: form_object.body,
      readonly: content_readonly?,
      language: "markdown"
    )
  end

  # Whether this file opens in the text editor rather than the viewer. The file
  # itself answers — see ContentItemFacade#editable_as_text?.
  #
  # A refused save's text is the exception: it was typed in the editor, and
  # goes back into one whatever the file has become since, so "Keep both"
  # still has it to post. The version that arrived may not be text at all.
  def editable_as_text?
    return true if attachment? && stale && !form_object.body.nil?

    !!facade&.editable_as_text?
  end

  # A file that is not text has no body to type into, so editing it means
  # replacing it, and the panel is the drop zone — not a preview with a zone
  # around it. You came here to put something else in its place, and the file
  # you are leaving is named in the path bar above and shown on the page you
  # arrived from.
  #
  # Dropping stages the file into the form's own file field rather than
  # uploading it, so one Save writes one version — the new bytes and the new
  # name together, and either of them alone still works.
  #
  # Deliberately not a "Replace…" button. The zone is the affordance, and it is
  # a <label for> the hidden input, so a click opens the picker for anyone who
  # is not dragging.
  def attachment_panel(form)
    return attachment_editor(form) if !readonly && editable_as_text?
    return attachment_viewer if readonly

    render Ui::DropZoneComponent.new(
      input_name: "#{kind}[file]",
      input_id: "attachment_file",
      hint: t("factorin_library.content_items.page.drop_to_replace")
    )
  end

  # The same viewer the show page uses, minus its own chrome: the form has
  # already drawn a path bar, and two of them is one too many. The viewer's
  # mode toggle moves up into that bar (#attachment_mode_toggle).
  def attachment_viewer
    render attachment_viewer_component
  end

  # Preview vs source for a readonly attachment, for the form's path bar —
  # where the viewer would have put it had it drawn a bar of its own. nil for
  # anything with only one reading, and for the edit page, which shows an
  # editor or a drop zone rather than the viewer.
  def attachment_mode_toggle
    return nil unless attachment? && readonly

    attachment_viewer_component.mode_toggle_component
  end

  def attachment_viewer_component
    @attachment_viewer_component ||= Files::ViewerComponent.new(
      file_path: facade.path,
      file_content: file_content,
      file_size: facade.byte_size,
      mode: file_mode,
      source: Files::AttachmentSource.new(facade),
      viewer_editable: viewer_editable?,
      chrome: false
    )
  end

  def attachment_editor(form)
    render Ui::CodeEditorComponent.new(
      form: form,
      field_name: :body,
      textarea_id: "attachment_body",
      value: form_object.body,
      readonly: false,
      language: codemirror_language(facade.name)
    )
  end

  # Generate storage key for tab persistence
  def storage_key_for_tabs
    return nil if is_new?

    "#{kind}-#{facade.id}"
  end

  def storage_key_for_collapsible
    is_new? ? "#{kind}-new" : "#{kind}-#{facade.id}"
  end

  # Generate storage key for draft persistence (name + body).
  # New records use a fixed key since they have no ID yet.
  #
  # Keys are scoped by library — it is what keeps the ID-less "-new" keys from
  # colliding between libraries.
  def storage_key
    return nil if readonly

    base = is_new? ? "#{kind}-new" : "#{kind}-#{facade.id}"
    [draft_scope, base].compact.join("/")
  end

  private

  def draft_scope
    facade_library&.slug.presence
  end

  ActiveSupport.run_load_hooks(:content_items_page_component, self)
end
