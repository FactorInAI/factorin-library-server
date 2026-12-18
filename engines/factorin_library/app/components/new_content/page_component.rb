# frozen_string_literal: true

# The one interstitial behind every "New …" in the app.
#
# A note, a prompt, an attachment, a skill, a folder, a file inside a skill and
# whatever a host makes on a page of its own all answer the same two questions
# when you make one
# — where does it go, and are you bringing bytes or starting empty — so they all
# ask them here.
#
# Three parts, and a kind takes the ones that apply to it:
#
# * the path bar says where the thing will land — the folder the New menu was
#   opened on, not the verb that opened it;
# * a drop zone, for kinds whose content can arrive as files. It is the one in
#   Ui::DropZoneComponent, so a drop here draws the outline a drop anywhere else
#   does, wrapped in the form that actually posts it;
# * the calls to action — "create a blank one", and for a folder or a skill
#   "mirror a GitHub repository".
#
# Every zone here takes many files; a folder's and a skill's take a whole
# directory as well, which is what `directory:` is for.
#
# A caller may add a `notice`, drawn under the drop zone: what the page's
# host has to say about an upload (the note form's ContentItemControl#upload_notice).
class NewContent::PageComponent < FactorinLibrary::Component
  renders_one :notice

  # url           — where the files post
  # field_name    — the parameter they post as, "files[]" everywhere so far
  # accept        — picker filter; nil means anything
  # hint          — the words inside the zone: what may be dropped, and how big
  # max_file_size — the largest file accepted, in bytes: the host's limit
  #                 (FactorinLibrary.config), checked in the browser first
  # presign_url   — set only where bytes go straight to object storage
  # destination   — an optional Destination, when the form lets you retarget
  # directory     — true where a whole directory may be chosen as well as
  #                 files. The zone grows a second way in ("or choose a
  #                 folder"), and the uploader sends each file beside its
  #                 relative path, in batches, so the shape survives the trip
  Upload = Struct.new(
    :url, :field_name, :accept, :hint, :max_file_size,
    :submit_label, :presign_url, :destination, :directory
  )

  # A select for where the files land: `name` is the parameter, `options` the
  # [label, value] pairs, `selected` the one the context already implies.
  Destination = Struct.new(:name, :label, :hint, :options, :selected)

  # One card: somewhere to go that is not an upload.
  Action = Struct.new(:path, :label, :description)

  # Written out so Tailwind can see them; a computed class name is a class name
  # the compiler never finds.
  ACTION_COLUMNS = {1 => "sm:grid-cols-1", 2 => "sm:grid-cols-2", 3 => "sm:grid-cols-3"}.freeze

  # The words inside the zone, in one place so every kind says the same thing
  # the same way: what may be dropped, and how big it may be.
  def self.hint(accepting:, max_bytes:)
    I18n.t("factorin_library.new_content.page.hint",
      accepting: accepting, size: ActiveSupport::NumberHelper.number_to_human_size(max_bytes))
  end

  # destination_path — the folder the thing lands in, as a path; nil is the root
  # placeholder      — what the path bar calls the thing before it has a name:
  #                    ContentItem.untitled_name for a kind, "Untitled folder"
  #                    for a folder; nil is the locale's "Untitled"
  def initialize(heading:, destination_path: nil, placeholder: nil, upload: nil, actions: [],
    navigate_frame: nil)
    @heading = heading
    @destination_path = destination_path
    @placeholder = placeholder || I18n.t("factorin_library.new_content.page.untitled")
    @upload = upload
    @actions = Array(actions).compact
    @navigate_frame = navigate_frame
  end

  attr_reader :heading, :destination_path, :placeholder, :upload, :actions, :navigate_frame

  # The bar names the destination and nothing else. "new-note" and
  # "upload/attachments" described the form you were standing in; this describes
  # where what you are about to make will be, ending in the placeholder name it
  # will have until somebody types one. At the root that is "/Untitled note.md":
  # the slash is what says "the root" when there is no folder to say it. A
  # destination handed over with its own trailing slash (File.join with an empty
  # directory does that) is trimmed so the bar never shows "//".
  def file_path
    folder = destination_path.to_s.chomp("/")
    "#{folder}/#{placeholder}"
  end

  def upload? = upload.present?

  def actions? = actions.any?

  def action_columns = ACTION_COLUMNS.fetch([actions.size, 3].min, "sm:grid-cols-3")

  def input_id = "new-content-files"

  def directory? = upload.directory.present?

  def upload_data
    data = {controller: "upload-progress", action: "submit->upload-progress#submit", turbo: false}
    data[:"upload-progress-directory-value"] = true if directory?
    data[:"upload-progress-max-file-size-value"] = upload.max_file_size if upload.max_file_size
    if upload.presign_url.present?
      data[:"upload-progress-presign-url-value"] = upload.presign_url
      data[:"upload-progress-upload-url-value"] = upload.url
    end
    data
  end

  def submit_label = upload.submit_label.presence || I18n.t("factorin_library.new_content.page.upload")
end
