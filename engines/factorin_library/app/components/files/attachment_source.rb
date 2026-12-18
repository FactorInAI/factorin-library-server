# frozen_string_literal: true

# Where an attachment's URLs go, for Files::ViewerComponent: its library path,
# with the mode as a param. An attachment is bytes in the library, so one URL
# hands them over whatever they are.
class Files::AttachmentSource
  def initialize(attachment)
    @attachment = attachment
  end

  def download_url(binary: false) = page_path(mode: :download, download: true)

  def mode_url(mode) = page_path(mode: mode)

  def edit_url = page_path(mode: :edit)

  # The viewer's own flag (ContentAccess#editable?) already says whether the
  # attachment is under a mirror.
  def editable? = true

  def tree_path = nil

  def tree_url(_path) = nil

  def item = @attachment.item

  def mono? = false

  private

  def page_path(**) = LibraryPathBuilder.page_path(@attachment.path, library: @attachment.library, **)
end
