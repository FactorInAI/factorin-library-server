# frozen_string_literal: true

# "Syncing", beside the name of the thing that is. One component for every such
# place, so anything a GitSource keeps in step with a repository (a folder
# mirroring one, or whatever a host syncs the same way) is drawn alike.
#
# It reads `is_syncing?` off whatever it is given — a Folder, or anything else
# that delegates it to its GitSource — so the badge is the source's own answer
# rather than a flag a page worked out for itself.
#
# `refresh_url` makes it self-clearing: a sync is a background job, so the page
# that says it is running has to come back and find out that it is not. That
# belongs here, with the badge, rather than in a second block somewhere else on
# the page that has to remember to ask the same question.
class Mirrors::SyncBadgeComponent < FactorinLibrary::Component
  POLL_MS = 5000

  def initialize(sourceable:, refresh_url: nil, refresh_frame: nil, label: nil)
    @sourceable = sourceable
    @refresh_url = refresh_url
    @refresh_frame = refresh_frame
    @label = label
  end

  attr_reader :refresh_url, :refresh_frame

  def label = @label || t("factorin_library.mirrors.badge_syncing")

  def render? = !!@sourceable&.is_syncing?

  def refresh? = refresh_url.present?
end
