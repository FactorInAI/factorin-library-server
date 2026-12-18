# frozen_string_literal: true

# One file inside a skill. The form is Files::EditPageComponent; what is here is
# where a skill's files live and what their addresses are.
class Skills::FileEditPageComponent < Files::EditPageComponent
  # stale: the refusal of a save over a newer version of the file, on the
  # edit page it comes back to (ContentItems::StaleNoticeComponent).
  def initialize(skill:, file_form:, mode: nil, navigate_frame: nil, editable_as_text: true,
    renameable: true, stale: nil)
    @stale = stale
    @skill = skill
    @file_form = file_form
    @mode = mode
    @navigate_frame = navigate_frame
    @editable_as_text = editable_as_text
    @renameable = renameable
  end

  attr_reader :skill, :file_form, :mode, :navigate_frame

  def form_scope = :skill_file

  def new_record? = file_form.new_record?

  def directory = file_form.directory

  def filename = file_form.filename

  def body = file_form.body

  def form_errors = file_form.errors

  # A new file is always typed; an existing one is decided by its row, which the
  # controller asked (ContentItemFacade#editable_as_text?).
  def editable_as_text? = new_record? || @editable_as_text

  def renameable? = @renameable

  def save_url
    if new_record?
      helpers.skill_files_path(skill)
    else
      helpers.skill_file_action_path(skill, file_path: file_form.original_path)
    end
  end

  # cancel_url carries navigate_frame so the destination page stays modal-aware —
  # Edit links and further actions keep targeting the correct outer frame.
  def cancel_url
    new_record? ? helpers.new_skill_file_path(skill, **nf_opts) : show_path
  end

  def show_path
    helpers.skill_file_path(skill, file_path: file_form.original_path, mode: mode, **nf_opts)
  end

  # The same library path the skill itself shows, one level deeper.
  def display_path
    if new_record?
      "#{skill.path}/#{directory}#{filename.presence || Files::EditPageComponent.untitled}"
    else
      "#{skill.path}/#{file_form.file_path}"
    end
  end

  def storage_key
    new_record? ? "skill-#{skill.id}-file-new" : "skill-#{skill.id}-file-#{file_form.file_path.tr("/", "-")}"
  end

  # Folder rows, not a walk of the file tree — a directory somebody made and has
  # not put a file in yet is still somewhere they can put one.
  def existing_dirs = skill.directories

  # A rename changes the path in the URL, so the form carries the one it
  # opened, and the version it opened on, so a save over a newer one is
  # refused (VersionGuard), and the file it opened, so a save is not written
  # to another that has taken its path (StaleSaves#opened_on!).
  def hidden_fields(form)
    safe_join([
      form.hidden_field(:original_path, value: new_record? ? "" : file_form.original_path),
      (form.hidden_field(:base_version, value: file_form.base_version) unless new_record?),
      (form.hidden_field(:base_item_id, value: file_form.base_item_id) unless new_record?)
    ])
  end

  # The file changed while it was being edited: who changed it, and the ways on.
  def banner
    return unless @stale

    render ContentItems::StaleNoticeComponent.new(
      stale: @stale, base_version: file_form.base_version, opened_item_id: file_form.base_item_id,
      form_id: form_id, scope: form_scope
    )
  end

  private

  def nf_opts = navigate_frame.present? ? {navigate_frame: navigate_frame} : {}
end
