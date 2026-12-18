# On a library's settings: its export imports into the hosted edition
# (CloudAds, move_library).
module CloudAdLibrarySettingsController
  private

  def settings_notice
    ad = CloudAds.ad(:move_library)
    CloudAdComponent.new(ad: ad) if ad
  end
end
