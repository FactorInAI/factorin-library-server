# frozen_string_literal: true

# Keeps an open activity feed current (Activity::FeedComponent): what the
# shared write paths announce (LibraryChanges) tells every open feed of the
# library to load its newest page again. The engine subscribes it to those
# events itself (FactorinLibrary::Engine).
#
# It says that something happened and never what: each viewer's frame asks
# with their own session and is answered with what they may see, so a custom
# member listens to the same stream as everyone else.
#
# A broadcast failure never reaches the caller: the write it follows is
# already saved, so it is logged and dropped.
class LibraryActivityBroadcaster
  class << self
    def stream_for(library) = [library, "activity"]

    def broadcast_refresh(library:)
      return unless library

      Turbo::StreamsChannel.broadcast_action_to(stream_for(library), action: "reload_frame",
        target: Activity::FeedComponent::FRAME_ID)
    rescue => e
      Rails.logger.error("[LibraryActivityBroadcaster.broadcast_refresh] library_id=#{library&.id} #{e.class}: #{e.message}")
    end
  end
end
