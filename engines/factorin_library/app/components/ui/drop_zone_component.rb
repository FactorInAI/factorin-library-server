# frozen_string_literal: true

# A place a file can be dropped.
#
# One component for every such place, so the outline, the wording and the
# staging behavior are decided once. It stages into a real <input type="file">
# that sits inside whatever form encloses it — the component never uploads
# anything itself, which is what lets a drop and a rename land in the same save,
# and what lets the new-content interstitial put a submit button under it.
class Ui::DropZoneComponent < FactorinLibrary::Component
  # input_name    — the form parameter the file posts as ("attachment[file]")
  # input_id      — needed as well as the name because the hint is a <label for>,
  #                 which is what makes the zone clickable without any JS
  # hint          — the idle wording; keep it to what the person can do here
  # accept        — an accept attribute for the picker, e.g. "image/*"
  # max_file_size — read by upload_progress_controller before it sends anything,
  #                 so an oversized file is refused here rather than by the server
  # directory     — offer a second way in: a directory picker beside the file
  #                 picker. Two inputs rather than one, because `webkitdirectory`
  #                 makes an input directory-only, so one control cannot be both.
  #                 Dropping a directory on the zone walks it (file_drop_controller)
  #                 when the browser can hand over entries.
  # container_classes — how the zone sits in its parent. The default fills a
  #                 pane; a form gives it a height instead.
  def initialize(input_name:, input_id:, hint:, accept: nil, multiple: false,
    max_file_size: nil, directory: false,
    container_classes: "flex-1 min-h-0 flex flex-col p-6 md:p-8")
    @input_name = input_name
    @input_id = input_id
    @hint = hint
    @accept = accept
    @multiple = multiple
    @max_file_size = max_file_size
    @directory = directory
    @container_classes = container_classes
  end

  attr_reader :input_name, :input_id, :hint, :accept, :max_file_size, :container_classes

  def multiple? = @multiple

  def directory? = @directory

  def directory_input_id = "#{input_id}-directory"

  # Never reuses input_name: the uploader reads both inputs itself, and a
  # distinct name keeps a directory's files out of a plain form serialization.
  def directory_input_name = "directory_files[]"

  def directory_input_data
    data = {file_drop_target: "directory", action: "change->file-drop#stage"}
    data[:max_file_size] = max_file_size if max_file_size
    data
  end

  def input_data
    data = {file_drop_target: "input", action: "change->file-drop#stage"}
    data[:max_file_size] = max_file_size if max_file_size
    data
  end

  def drag_actions
    "dragenter->file-drop#enter dragover->file-drop#over " \
      "dragleave->file-drop#leave drop->file-drop#drop"
  end
end
