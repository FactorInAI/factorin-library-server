# frozen_string_literal: true

# The library's own page (LibraryRootController#show): its name and the
# library's actions, then what happened in it lately (Activity::FeedComponent).
# What is in the library is the tree's to show, beside it.
#
# Its actions stand where every other page's do: Edit, an admin's, and the
# Options menu (Pages::OptionsMenuComponent, kind :library) holding the ZIP
# export, an admin's, and Visualize, the library's plate. Both are about the
# whole library, so a member whose role does not reach all of it gets
# neither, and searching is every member's.
#
# A host adds to it from a module prepended through the
# :library_root_page_component load hook, reading #library, #user and
# #whole?:
#
#   notice           what is said above everything on a library closed to
#                    writes. Empty, the page says why it is closed
#                    (FactorinLibrary.config.closed_library_message).
#   before_sections  what comes between the name and the activity
#
# and through three hook methods, the engine's pages unless a host answers
# otherwise (nil for none): #settings_path, where the library's own settings
# are edited (LibrarySettingsController), #export_path, where the whole
# library downloads as a ZIP, both an admin's and drawn only for one, and
# #visualize_path, where it is drawn as one picture. A host's rows for the
# menu come in through the menu's own load hook.
class LibraryRoot::PageComponent < FactorinLibrary::Component
  renders_one :notice
  renders_many :before_sections

  # activity: the newest LibraryActivity::Page.
  # whole: the viewer's role reaches the whole library.
  # admin: the viewer manages the library.
  def initialize(library:, activity:, user: nil, whole: false, admin: false)
    @library = library
    @activity = activity
    @user = user
    @whole = whole
    @admin = admin
  end

  attr_reader :library, :user, :activity

  def whole? = @whole

  def admin? = @admin

  def closed? = library.read_only?

  def closed_message = FactorinLibrary.config.closed_library_message.call(library)

  def settings_path = helpers.library_settings_path(library.slug)

  def export_path = helpers.library_export_path(library.slug)

  def visualize_path = helpers.library_root_path(library.slug, mode: :visualize)

  def edit_path = (settings_path if admin?)

  def options_export_path = (export_path if admin?)

  # The Options menu: for a member whose role reaches the whole library, with
  # something in it.
  def options? = whole? && (options_export_path || visualize_path).present?

  ActiveSupport.run_load_hooks(:library_root_page_component, self)
end
