# frozen_string_literal: true

# The library's own page (LibraryRootController#show): its name and the
# library's actions, then a section per kind, each with its count, the way to
# make one and to see them all, and its most recent rows.
#
# A host adds to it from a module prepended through the
# :library_root_page_component load hook, reading #library, #user and
# #whole?:
#
#   notice           what is said above everything on a library closed to
#                    writes. Empty, the page says why it is closed
#                    (FactorinLibrary.config.closed_library_message).
#   before_sections  what comes between the name and the sections
#
# and through two hook methods, the engine's pages unless a host answers
# otherwise (nil for none): #settings_path, where the library's own settings
# are edited (LibrarySettingsController), and #export_path, where the whole
# library downloads as a ZIP. Both are an admin's, and drawn only for one.
class LibraryRoot::PageComponent < FactorinLibrary::Component
  renders_one :notice
  renders_many :before_sections

  # sections: one hash per kind, {kind:, count:, records:}, in order.
  # whole: the viewer's role reaches the whole library.
  # admin: the viewer manages the library.
  # adds: the page offers Add (ContentAccessControl#viewer_adds).
  def initialize(library:, sections:, user: nil, whole: false, admin: false, adds: false)
    @library = library
    @sections = sections
    @user = user
    @whole = whole
    @admin = admin
    @adds = adds
  end

  attr_reader :library, :user, :sections

  def whole? = @whole

  def admin? = @admin

  def adds? = @adds

  def closed? = library.read_only?

  def closed_message = FactorinLibrary.config.closed_library_message.call(library)

  def settings_path = helpers.library_settings_path(library.slug)

  def export_path = helpers.library_export_path(library.slug)

  def actions? = admin? && (settings_path || export_path).present?

  def title_for(section) = ContentItem.kind_label(section[:kind], plural: true)

  def view_all_path(section) = helpers.library_root_path(library.slug, kind: section[:kind])

  def add_path(section) = helpers.scoped_collection_path(section[:kind].to_sym, action: :new)

  # The rows a section lists, drawn the way the kind's own list draws them,
  # icon included.
  def rows_for(section)
    index_rows = LibraryIndexRows.new(library: library)
    section[:records].map do |record|
      index_rows.row(record,
        title: record.name,
        path: helpers.scoped_path(record, kind: section[:kind].to_sym),
        emblem: ContentItems::IconComponent.for_index(record, kind: section[:kind]),
        description: (record.respond_to?(:description) ? record.description.to_s.presence&.truncate(140) : nil))
    end
  end

  ActiveSupport.run_load_hooks(:library_root_page_component, self)
end
