# frozen_string_literal: true

# The library drawn as one picture (LibraryRootController#visualize): its
# plate, the growth wheel (LibraryPlate), with the library's stats beside it
# (LibraryStats), to download as an image or a looping video and post.
#
# The page draws the plate on a canvas from the layout the server worked out,
# with the one drawing the image and every frame of the video come from
# (library_plate_controller.js), so the page shows what downloads. Hovering a
# folder's slice, or arrowing to it on the focused plate, lights its links.
#
# Nothing on the plate names a file. The folders at the root are named, and
# the plate signed "Made with" at its foot, unless the person turns either
# off, which lasts only the visit.
#
# A host adds to it from a module prepended through the
# :library_visualization_page_component load hook, reading #library, #user,
# #plate and #stats: `overlays` is drawn under the plate, for a legend of its
# own. Its stats come in through LibraryStats#extra_stats and need nothing
# here.
class LibraryVisualization::PageComponent < FactorinLibrary::Component
  renders_one :overlays

  # plate: the LibraryPlate. stats: the LibraryStats.
  def initialize(library:, plate:, stats:, user: nil)
    @library = library
    @plate = plate
    @stats = stats
    @user = user
  end

  attr_reader :library, :plate, :stats, :user

  # Everything the drawing needs but the words its script already has
  # (factorin_library.js.library_plate): both layouts, and what the plate
  # says about this library.
  def plate_data
    plate.as_json.merge(
      library: library.name,
      as_of: t("factorin_library.library_plate.as_of", date: I18n.l(Date.current, format: t("factorin_library.library_plate.date_format"))),
      stats: stats.choices.map { |stat| {key: stat.key, value: number_or_text(stat.value), label: stat.label, on: shown?(stat)} },
      mark: helpers.asset_path("factorin_library/mark.svg"),
      brand: FactorinLibrary::Brand::NAME,
      file_name: "#{library.slug}-plate"
    )
  end

  # Whether the plate carries a stat until the person says otherwise.
  def shown?(stat) = stats.plate_stats.include?(stat)

  def number_or_text(value) = value.is_a?(Numeric) ? helpers.number_with_delimiter(value) : value

  ActiveSupport.run_load_hooks(:library_visualization_page_component, self)
end
