# frozen_string_literal: true

# One of the hosted edition's ads on a page (CloudAds#ad): a callout with its
# title, its sentence and a button to pricing. Every page ad this server
# shows is drawn here, so they read as one thing wherever they are.
#
#   render CloudAdComponent.new(ad: CloudAds.ad(:prompt_run))
#
# `spaced: true` gives it a form field's space below, for an ad drawn among a
# form's fields.
#
# Nothing renders for nil, which is what CloudAds answers with the ads off.
class CloudAdComponent < FactorinLibrary::Component
  def initialize(ad:, spaced: false)
    @ad = ad
    @spaced = spaced
  end

  def render? = @ad.present?

  # The sentence, with its help link where it says %{help}.
  def message
    return @ad.message unless @ad.help

    text, url = @ad.help
    before, after = @ad.message.split("%{help}", 2)
    safe_join([before, link_to(text, url, target: "_blank", rel: "noopener", class: "underline text-foreground"), after])
  end

  def call
    tag.aside(class: "#{"mb-6 " if @spaced}p-4 flex items-start gap-3 rounded-sm text-body-md #{Ui::Pill::FILLS[:info]} border #{Ui::Pill::HAIRLINES[:info]} #{Ui::AlertComponent::NO_HALO}",
      data: {cloud_ad: @ad.place}) do
      safe_join([
        render(Ui::IconComponent.new(:sparkle, class: "size-6 shrink-0")),
        tag.div(class: "flex-1 min-w-0") do
          safe_join([
            tag.p(@ad.title, class: "font-medium text-foreground"),
            tag.p(message, class: "mt-1 text-muted-foreground")
          ])
        end,
        link_to(@ad.link_text, @ad.url, target: "_blank", rel: "noopener", class: "btn btn-secondary btn-sm shrink-0")
      ])
    end
  end
end
