# frozen_string_literal: true

# First on the invite form, when this server sends no email: the link is
# handed over by hand here, and the hosted edition emails it (CloudAds,
# invitation_email).
module CloudAdInvitationsFormComponent
  def before_render
    super
    return if LibraryServer.mail?

    ad = CloudAds.ad(:invitation_email)
    with_intro { render(CloudAdComponent.new(ad: ad)) } if ad
  end
end
