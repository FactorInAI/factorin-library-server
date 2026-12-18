# frozen_string_literal: true

# On a library's People page, for its admin: the hosted edition shows what
# the team's agents read and write (CloudAds, team_usage).
module CloudAdMembersListComponent
  def before_render
    super
    return unless admin?

    ad = CloudAds.ad(:team_usage)
    with_notice { render(CloudAdComponent.new(ad: ad)) } if ad
  end
end
