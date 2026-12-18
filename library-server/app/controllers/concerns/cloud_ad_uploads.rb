# The hosted edition's ad after an upload that stored a Word document or a
# PDF as a file (CloudAds, document_import), whatever form it came through:
# the note form, the prompt form, the attachment form or a folder's upload.
# Included in each of their controllers through its load hook
# (config/initializers/cloud_ads.rb).
#
# A folder's upload arrives in batches and only the last one speaks
# (FoldersController#upload), so what the earlier batches stored is kept in
# the session until then.
module CloudAdUploads
  extend ActiveSupport::Concern

  SESSION_KEY = :cloud_ad_documents

  included do
    after_action :advertise_document_import, only: %i[upload create]
  end

  private

  def after_attachment_uploaded(attachment)
    super
    stored_documents << attachment.name if CloudAds.imported_there?(attachment.name)
  end

  def stored_documents = (@stored_documents ||= [])

  def advertise_document_import
    return unless response.successful? || response.redirection?

    folder_upload? ? advertise_folder_upload : show_import_ad(stored_documents)
  end

  def folder_upload? = is_a?(FoldersController) && action_name == "upload"

  # A folder's batch: the files it carried, noted until the batch that
  # speaks, which shows the ad for all of them.
  def advertise_folder_upload
    names = Array(session[SESSION_KEY]) + uploaded_folder_documents
    if params[:last_batch].present? || !request.format.json?
      session.delete(SESSION_KEY)
      show_import_ad(names)
    else
      session[SESSION_KEY] = names.last(50)
    end
  end

  def uploaded_folder_documents
    FolderUploader.entries_from(params).filter_map do |entry|
      name = File.basename(entry[:path].presence || entry[:file].original_filename.to_s)
      name if CloudAds.imported_there?(name)
    end
  end

  def show_import_ad(names)
    ad = CloudAds.import_ad(names.uniq)
    flash[:cloud_ad] = ad if ad
  end
end
