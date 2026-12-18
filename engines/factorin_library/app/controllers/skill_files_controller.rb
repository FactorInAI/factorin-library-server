# A file inside a skill: its page, and making, editing, renaming and deleting
# one. Addressed by the skill's path plus the file's own within it
# (LibraryController hands the request over).
class SkillFilesController < FactorinLibrary::ApplicationController
  include ContentItemControl
  include FilePreviewHelper
  include ContentAccessControl
  include LibraryPaths
  include UploadSanitization
  include StaleSaves

  # A skill's files are viewable by whoever can view the parent skill: a
  # member whose library role reads, or one whose LibraryGrant covers it.

  before_action :set_skill
  # Every action here answers for a record under the skill (GrantScoped). A
  # read is asked of the skill, and a write of what it touches, the way
  # SkillFileManager asks it: the file, the directory, or the directory a new
  # file lands in (#grant_write_target).
  grant_scoped_reads :show
  grant_scoped_writes :new, :create, :upload, :edit, :update, :destroy, :destroy_directory

  def show
    return unless set_content_access(@skill)

    file_path = params[:file_path]
    content = manifest?(file_path) ? @skill.body : file_body(file_path)

    if content.nil?
      respond_to do |format|
        format.html { redirect_to skill_path, alert: t("factorin_library.flash.skill_files.file_not_found", path: file_path) }
        format.json { render json: {error: t("factorin_library.flash.skill_files.not_found")}, status: :not_found }
      end
      return
    end

    @file_path = file_path
    @file_content = content
    @file_form = SkillFileForm.new({}, skill: @skill, file_path: file_path, content: content)
    # Edit is the file's question, as the write is (#grant_write_target): a
    # grant on this file's directory edits it where the skill's role only reads.
    if (item = SkillFileManager.find_file(skill_id: @skill.id, path: file_path))
      @viewer_editable = ContentAccess.for(current_user, item).editable?
    end

    if params[:mode].present?
      cookies[:file_viewer_mode] = {value: params[:mode], expires: 1.year.from_now, same_site: :lax}
    end

    @mode = params[:mode]&.to_sym || cookies[:file_viewer_mode]&.to_sym || :preview

    render :show
  end

  # Which form to open, from ?form= — the verb is already spoken for by
  # ?mode=new_file, which is how this action was reached. Blank is the
  # interstitial every kind gets: drop the files, or go and author one.
  def new
    return unless set_content_access(@skill)

    @skill_form = SkillForm.new({}, skill: @skill)
    @file_form = SkillFileForm.new({directory: params[:directory]}, skill: @skill)
    @mode = params[:form].to_s.presence
    @existing_dirs = (@skill.directories | %w[references/ scripts/ assets/]).sort
    render :new
  end

  def create
    @skill = SkillFileManager.add_file!(
      skill_id: @skill.id,
      directory: file_params[:directory],
      filename: file_params[:filename],
      body: file_params[:body],
      user: current_user
    )

    file_path = "#{file_params[:directory]}#{file_params[:filename]}"
    navigate_or_redirect(skill_file_path(@skill, file_path: file_path), notice: t("factorin_library.flash.skill_files.created"))
  rescue => e
    Rails.logger.error("Skill file creation failed: #{e.message}")
    redirect_back_or_to new_skill_file_path(@skill), alert: e.message
  end

  # Body params:
  #   files[]   — one or more uploaded files (preserves original filenames)
  #   directory — destination directory in the skill tree (required, e.g. "references/")
  def upload
    files = Array(params[:files]).compact_blank
    directory = params[:directory].to_s

    if files.empty?
      navigate_or_redirect(new_skill_file_path(@skill), alert: t("factorin_library.uploads.none_selected"))
      return
    end

    # A support file is measured against the limit that will actually apply to
    # it, the same way ContentItemUploading measures a library upload: markdown
    # becomes a note and has to fit in a version payload, anything else becomes
    # an attachment and gets the attachment ceiling.
    oversized = files.select do |f|
      f.size > (ContentItem.markdown_name?(f.original_filename) ? ContentVersion.max_size : AttachmentManager.max_size)
    end
    if oversized.any?
      names = oversized.map { |f| "\"#{f.original_filename}\"" }.join(", ")
      return render json: {error: t("factorin_library.flash.content_item_uploading.too_large", names: names)},
        status: :unprocessable_content
    end

    added = 0
    last_file_path = nil
    files.each do |file|
      filename = sanitize_upload_filename(file.original_filename)
      next if filename.blank?

      # Raw bytes, not UTF-8. A skill's support files are attachments — an
      # image or a PDF is stored the same way it is anywhere else in the
      # library, so there is nothing here to refuse.
      body = file.read

      @skill = SkillFileManager.add_file!(
        skill_id: @skill.id,
        directory: directory,
        filename: filename,
        body: body,
        user: current_user
      )
      added += 1
      last_file_path = "#{directory}#{filename}"
    end

    notice = t("factorin_library.flash.skill_files.uploaded", count: added)

    dest = (added == 1 && last_file_path) ? skill_file_path(@skill, file_path: last_file_path) : skill_path(@skill)
    navigate_or_redirect(dest, notice: notice)
  rescue => e
    Rails.logger.error("Skill file upload failed: #{e.message}")
    navigate_or_redirect(new_skill_file_path(@skill), alert: e.message)
  end

  def edit
    file_path = params[:file_path]
    # One read of the file's current version gives both what the editor shows
    # and the number the form posts back, so the base is never a version
    # newer than the text the person was shown.
    item = SkillFileManager.find_file(skill_id: @skill.id, path: file_path)
    version = item&.current_version
    content = editor_content(file_path, item, version)

    if content.nil?
      redirect_to skill_path(@skill), alert: t("factorin_library.flash.skill_files.file_not_found", path: file_path) and return
    end

    @file_form = SkillFileForm.new({}, skill: @skill, file_path: file_path, content: content,
      base_version: version&.version_number, base_item_id: item&.id)
    assign_edit_page(file_path)

    render :edit
  end

  def update
    file_path = params[:file_path]
    original_path = file_params[:original_path].presence || file_path
    return keep_both(original_path) if keeping_both?(file_params)

    # Asked here for the refusal's sake, and again by the service of the row
    # it holds (`base_item_id`): the path is resolved once more there.
    opened_on!(SkillFileManager.find_file(skill_id: @skill.id, path: original_path), file_params)
    @skill = if manifest?(original_path)
      # The manifest's prose, and only its prose. Its frontmatter is the skill's
      # own bookkeeping — the name, the description, and whatever a sync brought
      # from upstream — so it is re-composed around what was typed rather than
      # parsed back out of it. That is what makes the fields on the skill's page
      # the only way to change them: there is no second editor for the same
      # values, so there is nothing to keep in step.
      SkillManager.update!(skill_id: @skill.id, body: file_params[:body].to_s, user: current_user,
        base_version: file_params[:base_version], base_item_id: file_params[:base_item_id])
    else
      SkillFileManager.update_file!(
        skill_id: @skill.id,
        original_path: original_path,
        directory: file_params[:directory],
        filename: file_params[:filename],
        user: current_user,
        base_version: file_params[:base_version],
        base_item_id: file_params[:base_item_id],
        **replacement_content(original_path)
      )
    end

    new_path = manifest?(original_path) ? SkillMd::FILENAME : "#{file_params[:directory]}#{file_params[:filename]}"
    navigate_or_redirect(skill_file_path(@skill, file_path: new_path), notice: t("factorin_library.flash.skill_files.updated"))
  rescue VersionGuard::Stale => e
    respond_to_stale(e, original_path)
  rescue => e
    Rails.logger.error("Skill file update failed: #{e.message}")
    redirect_back_or_to edit_skill_file_path(@skill, file_path: file_params[:original_path].presence || file_path), alert: e.message
  end

  def destroy
    file_path = params[:file_path]

    SkillFileManager.delete_file!(
      skill_id: @skill.id,
      file_path: file_path,
      user: current_user
    )

    navigate_or_redirect(skill_path(@skill), notice: t("factorin_library.flash.skill_files.deleted"))
  rescue => e
    Rails.logger.error("Skill file deletion failed: #{e.message}")
    redirect_to skill_file_path(@skill, file_path: file_path), status: :see_other, alert: e.message
  end

  def destroy_directory
    dir_path = params[:dir_path]

    SkillFileManager.delete_directory!(
      skill_id: @skill.id,
      directory: dir_path,
      user: current_user
    )

    navigate_or_redirect(skill_path(@skill), notice: t("factorin_library.flash.skill_files.directory_deleted"))
  rescue => e
    Rails.logger.error("Skill directory deletion failed: #{e.message}")
    redirect_to skill_path(@skill), alert: e.message
  end

  private

  # SKILL.md is a file in the skill and is read and edited like one — with one
  # exception, in both directions: its frontmatter never appears. That block is
  # the app's bookkeeping, and the skill's own page is where those fields are
  # set; showing them here would be a second editor for the same values, which
  # is a thing to keep in step rather than a feature. It also cannot be renamed
  # or moved: a skill is a folder with a SKILL.md in it, and a SKILL.md
  # somewhere else is not that.
  def manifest?(file_path)
    file_path.to_s.casecmp(SkillMd::FILENAME).zero?
  end

  # What the edit view reads besides the file's form.
  def assign_edit_page(file_path)
    @mode = params[:mode]&.to_sym || cookies[:file_viewer_mode]&.to_sym || :preview
    @skill_form = SkillForm.new({}, skill: @skill)
    @editable_as_text = editable_as_text?(file_path)
    @renameable = !manifest?(file_path)
  end

  # A save over a newer version (StaleSaves). Text comes back in the editor
  # with the notice. A dropped file cannot be handed back to a form, and is
  # still where it was dropped from, so that save is refused in a line.
  def respond_to_stale(error, original_path)
    if file_params[:body].nil?
      return navigate_or_redirect(edit_skill_file_path(@skill, file_path: original_path),
        alert: t("factorin_library.flash.stale_saves.dropped_file",
          name: File.basename(original_path), version: error.current_version.version_number))
    end

    render_stale_edit(error) do
      @file_form = SkillFileForm.new(file_params, skill: @skill)
      @file_form.original_path = original_path
      assign_edit_page(original_path)
      # What was typed is text, whatever the file has become since: a file
      # replaced by bytes no editor opens would otherwise draw a drop zone,
      # and "Keep both" would save an empty copy.
      @editable_as_text = true
    end
  end

  # "Keep both": what the person typed becomes a new file beside the one that
  # changed, in the directory it is in, and that one is left as it is.
  def keep_both(original_path)
    item = SkillFileManager.find_file(skill_id: @skill.id, path: original_path)
    raise ArgumentError, t("factorin_library.flash.skill_files.file_not_found", path: original_path) unless item

    directory = original_path.include?("/") ? "#{File.dirname(original_path)}/" : ""
    # A skill's file keeps to the names the skill editor takes.
    filename = ContentItem.sibling_name(
      library: item.library, folder_id: item.folder_id, name: item.name, label: t("factorin_library.flash.stale_saves.copy"), hyphenated: true
    )
    @skill = SkillFileManager.add_file!(
      skill_id: @skill.id, directory: directory, filename: filename, body: file_params[:body].to_s, user: current_user
    )
    navigate_or_redirect(skill_file_path(@skill, file_path: "#{directory}#{filename}"), notice: t("factorin_library.flash.stale_saves.saved_as", name: filename))
  rescue => e
    Rails.logger.error("Skill file copy failed: #{e.message}")
    redirect_back_or_to edit_skill_file_path(@skill, file_path: original_path), alert: e.message
  end

  # One file's contents, by one row lookup. Nil when there is no such file,
  # which is what every caller here branches on. An attachment that is text
  # answers as text (Attachment#text): a stored one's bytes come back
  # unencoded, which the viewer and the editor cannot render.
  def file_body(file_path)
    facade = SkillFileManager.find_file(skill_id: @skill.id, path: file_path)&.to_facade
    facade.try(:text) || facade&.body
  end

  # What the editor opens on, read from `version` and nothing later: the
  # manifest's prose (Skill#body, of that version), or a file's text.
  def editor_content(file_path, item, version)
    return (@skill.body if manifest?(file_path)) unless item && version

    if manifest?(file_path)
      payload = version.payload
      manifest = ContentItem::Frontmatter.render(user_frontmatter: payload["user_frontmatter"], body: payload["body"].to_s)
      SkillSchemaV1.parse_skill_md_safely(manifest)[:body]
    else
      facade = item.to_facade(version: version)
      facade.try(:text) || facade.body
    end
  end

  # Whether the file at this path opens in an editor. Asked of the row rather
  # than guessed from the name: a .zip and a .bin preview as nothing, so a
  # name-based guess would hand both a code editor over their own bytes.
  def editable_as_text?(path)
    item = SkillFileManager.find_file(skill_id: @skill.id, path: path)
    item.nil? || item.to_facade.editable_as_text?
  end

  # The bytes to store, or nil when this save is only a rename or a move.
  #
  # Three cases, told apart in this order: a dropped file replaces whatever was
  # there; a file that is text posts its editor's contents; a file that is not
  # posts neither, and nil is what says its bytes stay exactly as they are.
  def replacement_content(original_path)
    upload = file_params[:file]
    return {body: upload.read, content_type: upload.content_type} if upload.respond_to?(:tempfile)
    return {body: file_params[:body]} if editable_as_text?(original_path)

    {}
  end

  def set_skill
    @skill = Skill.load_by_scope!(library: current_library, path: params[:slug])
  rescue ActiveRecord::RecordNotFound
    respond_to do |format|
      format.html { redirect_to not_found_redirect_path, alert: t("factorin_library.flash.skills.not_found") }
      format.json { render json: {error: t("factorin_library.flash.skills.not_found")}, status: :not_found }
    end
  end

  # What the write touches, which is what SkillFileManager asks the role of:
  # the file edited or removed, the directory removed, or where a new file
  # lands. Anything not there to find falls back to the skill, and the action
  # says what is missing.
  def grant_write_target
    return unless @skill

    target = case action_name
    when "new" then SkillFileManager.destination_for(skill_id: @skill.id, directory: params[:directory])
    when "create" then SkillFileManager.destination_for(skill_id: @skill.id, directory: file_params[:directory])
    when "upload" then SkillFileManager.destination_for(skill_id: @skill.id, directory: params[:directory])
    when "destroy_directory" then SkillFileManager.find_directory(skill_id: @skill.id, path: params[:dir_path])
    when "update" then SkillFileManager.find_file(skill_id: @skill.id, path: file_params[:original_path].presence || params[:file_path])
    else SkillFileManager.find_file(skill_id: @skill.id, path: params[:file_path])
    end
    target || @skill
  end

  def file_params
    params.fetch(:skill_file, {}).permit(:directory, :filename, :body, :original_path, :file, :base_version, :base_item_id, :keep_both)
  end
end
