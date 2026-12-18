# frozen_string_literal: true

# Save and Cancel for a file form, in its path bar.
#
# The button submits by form id rather than by sitting inside the form, because
# the path bar is drawn above the form's own scroll pane — the same arrangement
# the content-item form uses. `extra` is for an action a caller adds beside
# them; a skill's file has none, since it is deleted from the tree.
class Files::EditActionsComponent < FactorinLibrary::Component
  renders_one :extra

  def initialize(form_id:, submit_label:, cancel_url:, navigate_frame: nil, host_frame: nil)
    @form_id = form_id
    @submit_label = submit_label
    @cancel_url = cancel_url
    @navigate_frame = navigate_frame
    @host_frame = host_frame
  end

  attr_reader :form_id, :submit_label, :cancel_url, :navigate_frame, :host_frame

  def submit_data = {turbo_frame: navigate_frame.presence || "_top"}

  # Cancel discards the local draft and carries the frame the page was opened
  # in, so the destination stays modal-aware.
  def cancel_data
    {
      action: "click->unsaved-text#discardDraft",
      unsaved_text_navigate_frame_param: host_frame,
      unsaved_text_cancel_url_param: cancel_url
    }.compact
  end
end
