# frozen_string_literal: true

# This server's half of a mirror's source (Mirrors::SourceComponent), through
# the :mirrors_source_component load hook, where the hosted edition does what
# this server does not:
#
#   notice            first on a new mirror's form, when this server has no
#                     GitHub token: only a public repository mirrors here, so
#                     add a token (the README says how) or move to the hosted
#                     edition, where a connected GitHub account mirrors a
#                     private one (CloudAds, private_mirrors).
#   credential_field  on that form, what the repository is cloned with: with
#                     no token, nothing where the notice says so, and the same
#                     fact plainly with the ads off; with one, the engine's
#                     line about the server's token.
#   extra_settings    on a mirror's own page, when the ads show: "Save changes
#                     to GitHub", off and out of reach, since a mirror is
#                     read-only here. The ad above the mirror's name says
#                     what it does there (CloudAdFoldersPageComponent).
module CloudAdMirrorsSourceComponent
  def before_render
    super
    if new_record?
      add_private_mirrors_notice unless LibraryServer.github_token?
    elsif own_page? && CloudAds.shown?
      with_extra_settings(builder: ->(_fields) { writing_switch })
    end
  end

  private

  def add_private_mirrors_notice
    ad = CloudAds.ad(:private_mirrors)
    with_notice { render(CloudAdComponent.new(ad: ad)) } if ad
    line = NoTokenLine.new(shown: ad.nil?)
    with_credential_field(builder: ->(_fields) { line })
  end

  def writing_switch
    Ui::ToggleSwitchComponent.new(checked: false, disabled: true, label: t("cloud_ads.mirror_write.switch"),
      title: t("cloud_ads.mirror_write.switch_title"))
  end

  # Drawn in place of the engine's line about the server's token, which this
  # server does not have: empty under the ad that says so, and the fact alone
  # with the ads off.
  class NoTokenLine < FactorinLibrary::Component
    def initialize(shown:)
      @shown = shown
    end

    def call
      return "" unless @shown

      tag.div(t("cloud_ads.private_mirrors.no_token"), class: "form-group text-body-md text-muted-foreground")
    end
  end
end
