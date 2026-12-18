# frozen_string_literal: true

# The Turbo Frame a component was rendered into.
#
# Cancel links and form submissions have to target the frame the view is
# actually in, or they navigate the wrong part of the page. The Turbo-Frame
# request header answers that; `navigate_frame` covers a direct render with no
# prior frame request, so a modal stays a modal either way.
#
# Includers must respond to `navigate_frame`.
module HostFrame
  def host_frame
    helpers.controller.request.headers["Turbo-Frame"].presence || navigate_frame || "_top"
  end
end
