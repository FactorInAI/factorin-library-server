# The note form's word about the hosted edition, under its drop zone
# (ContentItemControl#upload_notice): there a Word document or a PDF dropped
# here becomes a note (CloudAds, note_form). The toast after such an upload
# is CloudAdUploads'.
module CloudAdNotesController
  private

  def upload_notice
    ad = CloudAds.ad(:note_form)
    CloudAdComponent.new(ad: ad) if ad
  end
end
