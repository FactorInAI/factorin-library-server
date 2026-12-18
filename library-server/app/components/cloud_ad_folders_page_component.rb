# frozen_string_literal: true

# This server's half of a folder's page (Folders::PageComponent), through the
# :folders_page_component load hook, above the name of a saved one: on a
# mirror, the hosted edition's ad says a change made to it there is saved to
# GitHub (CloudAds, mirror_write); on a skill, that an agent following it
# there calls the APIs and accounts it needs (CloudAds, integrations). A
# mirrored skill gets the mirror's, one ad to a page.
module CloudAdFoldersPageComponent
  def before_render
    super
    return if new_record?

    place = if mirror? then :mirror_write
    elsif skill? then :integrations
    end
    ad = place && CloudAds.ad(place)
    with_notice { render(CloudAdComponent.new(ad: ad)) } if ad
  end
end
