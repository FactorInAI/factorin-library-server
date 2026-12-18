# frozen_string_literal: true

# A library's settings (/libraries/:library_slug/settings), an admin's: its
# name and its slug, which is the first segment of every address in it, and
# the whole library as a ZIP (#export), and such a ZIP, from this server or
# another, brought into it (#import).
#
# A new slug is the library's address from the moment it is saved, and the
# old one names nothing: a bookmark or a link written with it stops working,
# which the form says beside the field.
#
# A closed library keeps its settings: its name and address are not its
# content, and renaming one is no write to what it holds. An import is, and
# is refused there as any other write.
#
# A host adds to the page through a named call, filled by a module included
# through the :library_settings_controller load hook:
#
#   settings_notice  what the host has to say about the library as a whole,
#                    drawn under the page's header. Nil here.
class LibrarySettingsController < FactorinLibrary::ApplicationController
  # The named calls' answers here, in a module of their own so that a host's,
  # included after it, takes their place.
  module HostCalls
    private

    def settings_notice = nil
  end
  include HostCalls

  skip_read_only_guard! only: :update
  before_action :ensure_can_administer
  helper_method :settings_notice

  # GET /libraries/:library_slug/settings
  def edit
    @library = current_library
  end

  # PATCH /libraries/:library_slug/settings. The form edits a copy of the
  # library, so a refused name or slug never reaches the one the layout
  # draws its links from.
  def update
    @library = Library.find(current_library.id)
    @library.assign_attributes(params.expect(library: [:name, :slug]))
    @library.require_explicit_slug = true

    if @library.save
      redirect_to library_settings_path(@library.slug), notice: t("factorin_library.library_settings.updated")
    else
      render :edit, status: :unprocessable_content
    end
  end

  # GET /libraries/:library_slug/export: every folder and file in the
  # library, as a ZIP of the paths they have here (LibraryExporter).
  def export
    send_data LibraryExporter.new(library: current_library).call,
      type: "application/zip", disposition: "attachment", filename: "#{current_library.slug}-export.zip"
  end

  # POST /libraries/:library_slug/import: a library's export added to this
  # library, its mirrors made again from their repositories (LibraryImporter).
  def import
    archive = params[:archive]
    unless archive.respond_to?(:read)
      return redirect_to library_settings_path(current_library.slug), alert: t("factorin_library.library_import.choose")
    end

    result = LibraryImporter.call(library: current_library, archive: archive, user: current_user)
    flash[:alert] = result.alert if result.alert
    redirect_to library_root_path(current_library.slug), notice: result.notice
  rescue LibraryImporter::Error, FolderUploader::Error => e
    redirect_to library_settings_path(current_library.slug), alert: e.message
  end

  ActiveSupport.run_load_hooks(:library_settings_controller, self)
end
