# frozen_string_literal: true

# Editing one file, wherever that file lives.
#
# A skill's support file, and any file a host keeps in a tree of its own, are
# the same form with different route helpers: a path bar with Save and Cancel,
# a directory and a filename, and then either an editor or a drop zone
# depending on whether the bytes are text, so it is written once, with one
# answer to "is this text".
#
# Subclasses supply what actually differs: the scope, the URLs, and three
# optional pieces of chrome (a banner above the form, an extra path-bar action,
# a hidden field). A host's own subclass, rendered on its own page, fills the
# first two as any caller does. ViewComponent compiles this class's template into a `call`
# method, which a subclass with no template of its own inherits — so the ERB is
# written once.
class Files::EditPageComponent < FactorinLibrary::Component
  include HostFrame
  include FilePreviewHelper

  # ── What every subclass must answer ──────────────────────────────────────

  def form_scope = raise(NotImplementedError, "#{self.class}#form_scope")

  def save_url = raise(NotImplementedError, "#{self.class}#save_url")

  def cancel_url = raise(NotImplementedError, "#{self.class}#cancel_url")

  # The path shown in the bar — the file's address as a person would write it.
  def display_path = raise(NotImplementedError, "#{self.class}#display_path")

  # Whether this file is the library's — which is what decides the icon's hue
  # (ContentItems::IconComponent). Every file this engine edits is; a host's
  # subclass for a file kept elsewhere answers no.
  def library_file? = true

  # What the bar calls a file that has no name yet; a word, not a slug, for
  # the same reason ContentItem.untitled_name is one.
  def self.untitled = I18n.t("factorin_library.files.untitled_file")

  def storage_key = raise(NotImplementedError, "#{self.class}#storage_key")

  def new_record? = raise(NotImplementedError, "#{self.class}#new_record?")

  def directory = raise(NotImplementedError, "#{self.class}#directory")

  def filename = raise(NotImplementedError, "#{self.class}#filename")

  def body = raise(NotImplementedError, "#{self.class}#body")

  # Whether the bytes are text. A new file always is — you are about to type it.
  def editable_as_text? = raise(NotImplementedError, "#{self.class}#editable_as_text?")

  # ── What a subclass may answer ───────────────────────────────────────────

  def existing_dirs = []

  # Whether this file can be renamed or moved. A skill's manifest cannot: it is
  # what makes its folder a skill, and only at that exact path.
  def renameable? = true

  # Rendered above the form: a caller's notice about the file.
  def banner = nil

  # An extra path-bar action beside Save and Cancel, such as deleting the file
  # from its own form. A skill's file has none: it is deleted from the tree.
  def extra_actions = nil

  # Rendered at the end of the form. The skill form carries the path it is
  # editing, since a rename changes the one in the URL.
  def hidden_fields(_form) = nil

  def form_errors = nil

  # ── Shared ───────────────────────────────────────────────────────────────

  def form_id = "#{form_scope}_form"

  def form_method = new_record? ? :post : :patch

  def submit_label = new_record? ? I18n.t("factorin_library.files.edit_page.create") : I18n.t("factorin_library.files.edit_page.save")

  def body_textarea_id = "#{form_scope}_body"

  def drop_input_name = "#{form_scope}[file]"

  def drop_input_id = "#{form_scope}_file"

  def editor_language
    codemirror_language(filename.presence || directory.to_s + "new-file")
  end
end
