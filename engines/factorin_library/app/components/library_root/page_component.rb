# frozen_string_literal: true

# The library's own page (LibraryRootController#show): its name and the
# library's actions, then what happened in it lately (Activity::FeedComponent).
# What is in the library is the tree's to show, beside it.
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
# and through two hook methods, the engine's pages unless a host answers
# otherwise (nil for none): #settings_path, where the library's own settings
# are edited (LibrarySettingsController), and #export_path, where the whole
# library downloads as a ZIP. Both are an admin's, and drawn only for one.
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

  def actions? = admin? && (settings_path || export_path).present?

  ActiveSupport.run_load_hooks(:library_root_page_component, self)
end
