# frozen_string_literal: true

# The menu beside the library's name in the header: each of the other
# libraries the person reaches (ReachableLibraries), with its letter, and
# switching to one (LibrarySwitchesController) makes it the one "/" opens and
# lands there. It is drawn when there is another library to switch to, or a
# host's footer link to follow.
#
# A host adds to it through one slot, filled from a module prepended through
# the :layout_library_switcher_component load hook:
#
#   footer_link  a link below the libraries, set off from them (where a
#                library is made or the person's libraries are managed, say)
#
# What a filling module reads: #library (the one being looked at) and #user.
class Layout::LibrarySwitcherComponent < FactorinLibrary::Component
  renders_one :footer_link

  def initialize(library:, user:)
    @library = library
    @user = user
  end

  attr_reader :library, :user

  def render? = user.present? && (others.any? || footer_link?)

  # Every library the person reaches but the one being looked at.
  def others
    @others ||= ReachableLibraries.for(user).libraries.where.not(id: library&.id).to_a
  end

  def switch_path(other) = helpers.library_switch_path(other.slug, return_to: helpers.library_root_path(other.slug))

  ActiveSupport.run_load_hooks(:layout_library_switcher_component, self)
end
