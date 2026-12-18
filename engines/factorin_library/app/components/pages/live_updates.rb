# frozen_string_literal: true

# What keeps a page live while it is open (ContentItems::PageComponent,
# Folders::PageComponent, `live_updates`): its content is drawn ahead of the
# page (a stream subscription), and `data` goes on the page's wrapper (the
# Stimulus controller that applies what the stream carries, and its values).
# The page adds its own controllers to the wrapper's beside a host's.
#
#   with_live_updates(data: {controller: "ticker", ticker_id_value: 1}) do
#     turbo_stream_from(record)
#   end
class Pages::LiveUpdates < FactorinLibrary::Component
  def initialize(data: {})
    @data = data
  end

  attr_reader :data

  def call = content
end
