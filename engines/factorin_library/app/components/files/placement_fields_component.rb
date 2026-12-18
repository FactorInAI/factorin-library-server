# frozen_string_literal: true

# Where a file goes and what it is called — the directory picker and the
# filename field, side by side.
#
# One component because both file forms draw the identical grid, and the two
# fields only mean anything together: a filename with no directory is not a
# place, and a directory with no filename is not a file.
class Files::PlacementFieldsComponent < FactorinLibrary::Component
  def initialize(form:, directory:, filename:, dirs: [], readonly: false)
    @form = form
    @directory = directory
    @filename = filename
    @dirs = dirs
    @readonly = readonly
  end

  attr_reader :form, :directory, :filename, :dirs, :readonly
end
