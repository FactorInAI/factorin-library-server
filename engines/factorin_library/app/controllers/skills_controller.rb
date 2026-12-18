# A skill's pages. A skill is a folder whose SKILL.md says what it is, so its
# page is a folder's page with the skill's own fields, and its files are
# SkillFilesController's.
#
# A host adds to a save through the named calls ContentItemControl lists,
# answered by a module it includes through the :skills_controller load hook.
class SkillsController < FactorinLibrary::ApplicationController
  include ContentItemControl
  include ContentKindIndex
  include FolderDestination
  # After FolderDestination: ContentMoving overrides its default_destination_folder_id.
  include ContentMoving
  include ContentAccessControl
  include LibraryPaths

  before_action :set_skill, only: [:show, :edit, :update, :destroy, :download, :move, :git_sync, :rollback_version]
  # The actions that answer for one record, and so for a member's role on it
  # (GrantScoped): a custom member reaches these and nothing else here, and a
  # write is open to anyone a grant lets write in the folder.
  # Version history goes with reading (ContentAccess#histories?), so a
  # rollback is a write like any other. git_sync stays the library role's: a
  # mirror connects a credential, which is the library's.
  grant_scoped_reads :show, :download, :index
  grant_scoped_writes :new, :create, :upload, :edit, :update, :destroy, :move, :rollback_version
  # A sync writes as the system, so the person asking for one is asked here
  # (RoleGuard asks every other write in its service).
  before_action -> { require_role_permits(:edit) }, only: [:git_sync]

  def index = render_content_index(:skill, SkillIndex)

  def show
    return unless set_content_access(@skill)

    render_skill_page(readonly: true)
  end

  def new
    set_editing_access
    @mode = params[:form].to_s.presence
    @skill_form = SkillForm.new({folder_id: params[:folder_id]})
    @folder_options = library_folder_options
    @destination_path = destination_path
  end

  def download
    return unless set_content_access(@skill)

    zip_data = SkillExporter.new(skill: @skill, user: current_user).call
    send_data zip_data,
      type: "application/zip",
      disposition: "attachment",
      filename: "#{@skill.name}.zip"
  end

  # POST …?mode=upload&kind=skill — one skill from the desktop: the folder it
  # lives in, or a ZIP of that folder. Either way it arrives the way a directory
  # upload arrives, each file beside the path it had on disk and in batches of
  # fifty, because Rack caps a request at 128 parts.
  #
  # A folder with no SKILL.md in it is not refused. The files are the person's
  # either way, so they land as a folder and the notice says why that is all
  # they are; the page they land on is the folder's.
  def upload
    result = SkillImporter.call(
      library: current_library,
      files: FolderUploader.entries_from(params),
      user: current_user,
      parent_folder: destination_folder(params[:folder_id])
    )
    url = result.skill? ? skill_path(result.skill) :
      LibraryPathBuilder.page_path(result.folder.path, library: current_library.slug)

    # Only the last batch speaks: the client sends one request per fifty files
    # and a flash per batch would stack up behind the one navigation at the end.
    if params[:last_batch].present? || !request.format.json?
      flash[:notice] = result.skill? ?
        t("factorin_library.flash.skills.uploaded", name: result.folder.name) :
        t("factorin_library.flash.skills.uploaded_as_folder", name: result.folder.name, refusal: result.refusal)
      flash[:alert] = result.files.alert if result.files.alert
    end

    respond_to do |format|
      format.json {
        render json: {url: url, created: result.files.created.size,
                      updated: result.files.updated.size, errors: result.files.errors}
      }
      format.any { redirect_to url }
    end
  rescue SkillImporter::ImportError, FolderUploader::Error, ArgumentError, ActiveRecord::RecordNotFound => e
    Rails.logger.warn("Skill upload failed: #{e.message}")
    render json: {error: e.message}, status: :unprocessable_content
  end

  def edit
    set_editing_access(@skill)
    render_skill_page(readonly: false)
  end

  def create
    @skill = SkillManager.create!(
      library: current_library,
      name: skill_params[:name],
      description: skill_params[:description],
      user: current_user,
      body: skill_params[:body],
      license: skill_params[:license],
      folder: destination_folder
    )

    after_content_saved(@skill)

    respond_to do |format|
      format.html {
        redirect_to skill_path(@skill), notice: t("factorin_library.flash.skills.created")
      }
      format.json { render json: SkillSerializer.new(@skill).as_json, status: :created }
    end
  rescue => e
    Rails.logger.error("Skill creation failed: #{e.message}")
    respond_with_service_error(e, redirect_url: new_skill_path)
  end

  def update
    before_content_update(@skill.folder)
    settings = mirror_settings(@skill.folder, :skill)

    if skill_content_params_present?
      SkillManager.update!(
        skill_id: @skill.id,
        user: current_user,
        name: skill_params[:name],
        description: skill_params[:description],
        body: skill_params[:body],
        license: skill_params[:license]
      )
    end
    move_to_selected_folder
    save_mirror_settings(@skill.folder.reload, settings)

    after_content_saved(@skill)

    # Reload facade so path reflects any rename/move, then redirect to canonical
    # URL. If the name changed the path will have changed too, so this corrects
    # the browser URL and re-renders the tree node nav with the updated link.
    @skill = Skill.load(@skill.id)
    respond_to do |format|
      format.html { redirect_to skill_path(@skill), notice: t("factorin_library.flash.skills.updated") }
      format.json { render json: {url: skill_path(@skill)} }
    end
  rescue => e
    Rails.logger.error("Skill update failed: #{e.message}")
    respond_with_service_error(e, redirect_url: edit_skill_path(@skill))
  end

  def destroy
    SkillManager.archive!(skill_id: @skill.id, user: current_user)
    respond_to do |format|
      format.html { redirect_back_or_to not_found_redirect_path, status: :see_other, notice: t("factorin_library.flash.skills.archived") }
      format.json { head :no_content }
    end
  end

  # This library's skills only. The picker that calls this writes a skill a
  # file can reach: a prompt's declaration names a skill by a path relative
  # to the prompt, which cannot cross libraries.
  def search
    query = params[:q].to_s.strip

    skill_indexes = SkillIndex.active
      .where(library: current_library)
      .search_by_name(query)
      .order(:path)

    render json: {
      skills: skill_indexes.map { |s| SkillIndexSerializer.new(s).as_json.merge(path: skill_path(s)) }
    }
  end

  # Sync the mirror this skill belongs to. A skill inside a mirror has no
  # source of its own; the whole repository comes to the ref in one clone.
  def git_sync
    mirror = @skill.folder.enclosing_mirror
    raise ArgumentError, t("factorin_library.flash.skills.not_synced", name: @skill.name) unless mirror

    FolderGitSyncer.sync!(mirror, force: params[:force].present?)
    redirect_back_or_to skill_path(@skill), notice: t("factorin_library.flash.skills.synced", name: mirror.name)
  rescue => e
    Rails.logger.error("Skill git_sync failed: #{e.class} #{e.message}")
    redirect_back_or_to skill_path(@skill), alert: t("factorin_library.flash.skills.sync_failed", message: e.message)
  end

  # POST …?mode=rollback_version&version_number=N — restore the whole skill to
  # the tree a skill version recorded, as a new version. Refused under a
  # mirror, where the way back is the mirror's ref.
  #
  # No editable check here, on purpose: for a member whose library role
  # writes, each way of not being editable is already refused with a better
  # answer than a 404. A closed library stops at ReadOnlyGuard, and a mirror is
  # SkillVersioner's RollbackError, which says where to go instead. Anyone
  # else is asked about the skill first (GrantScoped#authorize_granted_write),
  # and the role is asked again where the rollback is made (RoleGuard).
  def rollback_version
    version = SkillVersioner.rollback!(
      @skill.folder, to_version_number: params[:version_number].to_i, user: current_user
    )
    redirect_to skill_path(@skill), notice: t("factorin_library.flash.skills.rolled_back", name: @skill.name, version: version.version_number)
  rescue ActiveRecord::RecordNotFound
    redirect_to skill_path(@skill), alert: t("factorin_library.flash.skills.no_version", version: params[:version_number], name: @skill.name)
  rescue ContentItemRestorer::RollbackError, SkillVersioner::NotASkillError => e
    redirect_to skill_path(@skill), alert: e.message
  end

  private

  # A skill is a folder, so its page is a folder's page — the same component, the
  # same Edit / Save / Cancel, the same inline rename. What a skill adds is the
  # metadata a folder has no use for; what it does not add is SKILL.md's prose,
  # which is a file in the skill and has its own page.
  def render_skill_page(readonly:)
    @readonly = readonly
    @skill_form = SkillForm.new({}, skill: @skill)
    if @skill.manifest_error
      flash.now[:alert] = [
        t("factorin_library.flash.skills.invalid_manifest", file: SkillMd::FILENAME),
        (t("factorin_library.flash.skills.invalid_manifest_repair") if @content_access&.editable?)
      ].compact.join(" ")
    end
    render template: "skills/show"
  end

  def set_skill
    @skill = Skill.load_by_scope!(library: current_library, path: params[:slug])
  rescue ActiveRecord::RecordNotFound
    if action_name == "show"
      render_not_found
    else
      respond_to do |format|
        format.html { redirect_to not_found_redirect_path, alert: t("factorin_library.flash.skills.not_found") }
        format.json { render json: {error: t("factorin_library.flash.skills.not_found")}, status: :not_found }
      end
    end
  end

  # Edit and update also carry a skill's local metadata, which a mirror does
  # not close (ContentAccess#annotatable?): the page offers Edit wherever it
  # has something such a person may change (Folders::PageComponent
  # #edit_offered?), so the gate lets the same people in. What the repository owns is still refused
  # where it is written: SkillManager and MirrorReadOnly for the manifest, and
  # RoleGuard for the role on every write.
  def grant_write_allowed?(access)
    return super unless action_name.in?(%w[edit update])

    access.editable? || access.annotatable?
  end

  def move_service = SkillManager

  # SkillManager keys everything by the skill folder, not by a content item.
  def move_id_key = :skill_id

  # A skill IS a folder, so the folder it is "in" is its parent.
  def current_folder_id = @skill.folder.parent_id

  def skill_params
    params.fetch(:skill, {}).permit(:name, :description, :body, :license, :folder_id, *extra_permitted_params)
  end

  def skill_content_params_present?
    sp = skill_params
    %i[name description body license].any? { |k| sp[k].present? } ||
      sp.key?(:description) || sp.key?(:license)
  end

  ActiveSupport.run_load_hooks(:skills_controller, self)
end
