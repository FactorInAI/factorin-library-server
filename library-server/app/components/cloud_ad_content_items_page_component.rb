# frozen_string_literal: true

# This server's half of a file's page (ContentItems::PageComponent), through
# the :content_items_page_component load hook: above a saved prompt's name,
# the hosted edition's ad says an agent runs it there in the background
# (CloudAds, prompt_run).
module CloudAdContentItemsPageComponent
  def before_render
    super
    return unless prompt? && item

    ad = CloudAds.ad(:prompt_run)
    with_notice { render(CloudAdComponent.new(ad: ad)) } if ad
  end
end
