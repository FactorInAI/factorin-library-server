# frozen_string_literal: true

# The bar across the top of every page: the mark, the library's name, the
# library's links (Library and People), a link to the source of the code
# running (#source_link) under its legal notices, and the session menu, which carries
# the person's name and Sign out, or Log in for a visitor.
#
# A host adds to it through three slots, filled from a module prepended
# through the :layout_header_component load hook (its #before_render calls
# super and then fills them), each empty unless filled and leaving no gap:
#
#   nav_items           more links after Library and People, in the same
#                       line and lit by the same rule (Layout::NavItemComponent)
#   actions             what sits before the session menu at the right
#   session_menu_items  rows in the session menu, above Sign out
#
# and through six hook methods: #source_link, where the code running is
# published (FactorinLibrary.source_link, which AGPL section 13 asks a server
# to offer; nil draws no link, for a host whose own code is not published
# there), #mark, what is drawn in place of the still
# mark (an animated one, size-8; nil here), #library_page and #people_page,
# where the library's own page and its People page are (the engine's; each
# link is drawn only when there is one), #avatar_url, the picture on the
# menu's button (nil here: the person's initial), and #library_menu, what is
# drawn just before the library's name (the library switcher,
# Layout::LibrarySwitcherComponent, which a host adds to through its own
# slot).
#
# What a filling module reads: #library (nil outside one), #user (nil for a
# visitor), #member? and #whole? (whether the person belongs to the library,
# and whether their role reaches all of it), and #signed_in?.
class Layout::HeaderComponent < FactorinLibrary::Component
  # Where the license is read in full (AGPL section 5(d): how to view a copy
  # of it).
  LICENSE_URL = "https://www.gnu.org/licenses/agpl-3.0.html"

  renders_many :nav_items, Layout::NavItemComponent
  renders_one :actions
  renders_many :session_menu_items

  def initialize(library:, user:)
    @library = library
    @user = user
  end

  attr_reader :library, :user

  def signed_in? = user.present?

  def membership
    return unless library && user

    @membership = library.library_memberships.find_by(user: user) unless defined?(@membership)
    @membership
  end

  def member? = membership.present?

  def whole? = !!membership&.library_role&.whole?

  # Hook methods: what a host answers.
  def source_link = FactorinLibrary.source_link

  def mark = nil

  def library_page = library && helpers.library_root_path(library.slug)

  def people_page = library && helpers.library_members_path(library.slug)

  def avatar_url = nil

  def library_menu
    render(Layout::LibrarySwitcherComponent.new(library: library, user: user)) if signed_in? && library
  end

  # The person as the menu names them.
  def user_label = helpers.person_name(user)

  def user_initial = user_label.to_s.strip.first.to_s.upcase

  # Library and People, for a member: People only for a role that reaches
  # the whole library, since a custom member reaches only their folders.
  # Then whatever the host added. The one that claims the request most
  # specifically is lit.
  def all_nav_items
    @all_nav_items ||= begin
      items = []
      if member? && library_page
        items << Layout::NavItemComponent.new(label: t("factorin_library.header.library"), path: library_page,
          starts_with: [library_page, helpers.main_app.root_path])
      end
      if whole? && people_page
        items << Layout::NavItemComponent.new(label: t("factorin_library.header.people"), path: people_page, starts_with: people_page)
      end
      items += nav_items.map { |slot| Layout::NavItemComponent.new(label: slot.label, path: slot.path, starts_with: slot.starts_with) }
      current = items.max_by { it.match_length(request.path) }
      current.current = true if current&.match_length(request.path)&.positive?
      items
    end
  end

  ActiveSupport.run_load_hooks(:layout_header_component, self)
end
