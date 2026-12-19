# The web half of folder management. FolderManager makes, renames and
# archives the same Folder rows for every surface; this is the file
# browser's way in.
#
# A folder has a page, at its own library path, and it is the page the things
# that belong to a folder live on: its name, what it says about the license
# of everything inside it, whether it is a skill, and whatever a host keeps
# against the folder.
#
# new/edit are small forms rendered into the file frame from the
# browser's context menu, for making and renaming a folder in place.
#
# A host adds to a mirror's fields through #extra_git_source_attributes
# (ContentItemControl), answered by a module it includes through the
# :folders_controller load hook.
class FoldersController < FactorinLibrary::ApplicationController
  include FolderDestination
  # For the Turbo Stream toast helpers the drop target renders.
  include ContentItemControl
  include ContentAccessControl
  include LibraryPaths

  before_action :set_folder, only: [:show, :download, :edit, :update, :move, :convert, :git_sync, :destroy,
    :restore, :restore_diff, :apply_restore]
  # The actions that answer for one record, and so for a member's role on it
  # (GrantScoped): a custom member reaches these and nothing else here, and a
  # write is open to anyone a grant lets write in the folder.
  # A mirror's sync and settings are not among them: a mirror connects a
  # credential, which is the library's.
  grant_scoped_reads :show, :download
  grant_scoped_writes :new, :create, :upload, :edit, :update, :move, :convert, :destroy, :restore, :restore_diff, :apply_restore
  # A restore archives what was created since, so it is offered to whoever
  # the role lets archive in the folder, and anyone else gets the 404 a
  # missing folder gets. FolderRestorer asks the same of the role (RoleGuard).
  before_action :require_restorable, only: [:restore, :restore_diff, :apply_restore]
  # A sync writes as the system, and a mirror's settings have no service, so
  # the person asking is asked here (RoleGuard asks every other write in its
  # service).
  before_action -> { require_role_permits(:edit) }, only: [:git_sync]

  # The folder's own page, reached by its library path. Read first, edited
  # deliberately — the same two states a content item's page has.
  #
  # A LibraryGrant covers its folder and everything under it, so ContentAccess
  # answers for the folder the way it does for an item inside it. A passage,
  # the folder a custom member's tree draws only to hang a granted one under,
  # is not readable and is a 404 here.
  def show
    return unless set_content_access(@folder)

    render_folder_page(readonly: true)
  end

  # GET /:library_slug/*path?mode=download
  def download
    return unless set_content_access(@folder)

    send_data FolderExporter.new(folder: @folder).call,
      type: "application/zip", disposition: "attachment", filename: "#{@folder.name}.zip"
  end

  # GET /folders/new?folder_id=… — folder_id is the parent the menu was opened
  # on. With no ?form= this is the interstitial every other kind gets: a zone
  # that takes a directory (or loose files) and keeps its shape, and two cards
  # for the ways a folder arrives without one — empty, or as a mirror of a
  # repository.
  def new
    @mode = params[:form].to_s.presence
    return render_not_found if @mode == "mirror" && !library_role_writes?

    set_editing_access
    @folder = current_library.folders.new(parent_id: params[:folder_id].presence)
    @parent = @folder.parent
    @folder_form = FolderForm.new({folder_id: @parent&.id})
    @folder_options = library_folder_options
  end

  # Both ways in post here. A repository comes with the folder or not at all:
  # `git_source_attributes` is accepted on create and nowhere else, which is
  # what makes a mirror a mirror for good.
  #
  # And only from a member whose library role writes. A mirror connects the
  # library to a repository and runs a sync of it, and a grant reaches one
  # folder's content, never the library's connections. The
  # same 404 a write outside a grant gets, so a crafted POST learns nothing
  # the form did not offer.
  def create
    mirror_attrs = git_source_attributes
    return render_not_found if mirror_attrs && !library_role_writes?

    folder = Folder.transaction do
      FolderManager.create!(
        library: current_library,
        name: folder_params[:name],
        parent: destination_folder(folder_params[:folder_id]),
        user: current_user
      ).tap { |created| created.create_git_source!(**mirror_attrs) if mirror_attrs }
    end

    return mirror_created(folder) if mirror_attrs

    # To the folder just made, where its first files go, not back to the root;
    # navigate_or_redirect because the form sits in main_content, and a plain
    # redirect would draw the folder in the frame and leave the address bar on
    # the form.
    navigate_or_redirect(LibraryPathBuilder.page_path(folder.path, library: current_library.slug),
      notice: t("factorin_library.flash.folders.created", name: folder.name))
  rescue => e
    render_create_error(e, mirror: mirror_attrs.present?)
  end

  # POST /folders/upload — a directory from the desktop, its shape kept:
  # folders as folders, files as files, a folder holding SKILL.md as a skill.
  #
  # The client sends the directory in batches, because Rack caps a request at
  # 128 parts and a skill with a references/ directory passes 64 files without
  # trying. Each `files[i][file]` travels beside its `files[i][path]` — Rack
  # keeps only a filename's basename — and every batch answers with JSON
  # saying where to go, so the client navigates once after the last. A blank
  # `folder_id` is the library root.
  def upload
    destination = destination_folder(params[:folder_id])
    result = FolderUploader.call(
      library: current_library, folder: destination, files: FolderUploader.entries_from(params), user: current_user
    )

    # The folder a directory became, else the destination: every batch of one
    # directory carries its name, so each answers the same whatever it changed.
    # A folder inside a skill has no page of its own, so it lands on the skill,
    # or on the root when the skill is not the uploader's to read (a grant on
    # a folder inside it alone).
    landing = result.folder || destination
    if landing&.in_skill?
      skill = landing.enclosing_skill
      landing = ContentAccess.for(current_user, skill).viewable? ? skill : nil
    end
    url = landing ?
      LibraryPathBuilder.page_path(landing.path, library: current_library.slug) :
      library_root_path(current_library.slug)
    # Only the last batch speaks: the client sends one request per 64 files and
    # a flash per batch would stack up behind the one navigation at the end.
    if params[:last_batch].present? || !request.format.json?
      flash[:notice] = result.notice
      flash[:alert] = result.alert if result.alert
    end

    respond_to do |format|
      format.json { render json: {url: url, created: result.created.size, updated: result.updated.size, errors: result.errors} }
      format.any { redirect_to url }
    end
  rescue FolderUploader::Error, ArgumentError, ActiveRecord::RecordNotFound => e
    Rails.logger.warn("Folder upload failed: #{e.message}")
    render json: {error: e.message}, status: :unprocessable_content
  end

  def edit
    set_editing_access(@folder)
    render_folder_page(readonly: false)
  end

  # The folder's own page, saving whatever it sent. Whichever keys are present
  # are the ones that change.
  def update
    settings = mirror_settings(@folder, :folder)
    updated = FolderManager.update!(
      folder_id: @folder.id,
      name: folder_params[:name],
      license: folder_params[:license],
      user: current_user,
      # Only when the form posts a place other than the one the folder is in:
      # `parent:` present at all means "move it", the page's form posts the
      # place it already has with every save, and the rename form from the
      # context menu says nothing about where the folder lives.
      **(moved_to?(folder_params) ? {parent: destination_folder(folder_params[:folder_id])} : {})
    )
    @folder = updated
    save_mirror_settings(@folder, settings)
    navigate_or_redirect(folder_page_path, notice: t("factorin_library.flash.folders.saved", name: @folder.name))
  rescue MirrorSettingsRefused => e
    redirect_to LibraryPathBuilder.page_path(@folder.path, library: current_library.slug, mode: :edit), alert: e.message
  rescue ActiveRecord::RecordInvalid => e
    # The page is a page, not a panel with an error slot: it says what went
    # wrong where every other refusal on a folder says it.
    redirect_to LibraryPathBuilder.page_path(@folder.path, library: current_library.slug),
      alert: e.record.errors.full_messages.to_sentence
  end

  # PATCH /folders/:id/move — the drag-and-drop target; folder_id is the
  # destination parent (blank = the library root).
  def move
    destination = destination_folder(params[:folder_id])
    moved_from = library_page_path_for(@folder)
    FolderManager.move_to_folder!(folder_id: @folder.id, folder: destination, user: current_user, source: "editor")
    respond_to do |f|
      f.turbo_stream do
        render_move_turbo_stream(
          message: t("factorin_library.flash.folders.moved"),
          moved_from: moved_from,
          moved_to: library_page_path_in(destination, @folder.name)
        )
      end
    end
  rescue => e
    render_error_turbo_stream(message: move_refusal_message(e))
  end

  # PATCH /folders/:id/convert?kind=skill|folder — a skill is a folder whose
  # kind says so, so this changes one column either way.
  def convert
    folder = if params[:kind].to_s == "skill"
      FolderManager.convert_to_skill!(folder_id: @folder.id, user: current_user)
    else
      FolderManager.convert_to_folder!(folder_id: @folder.id, user: current_user)
    end
    redirect_to folder.skill? ? skill_path(folder.to_facade) : library_root_path(current_library.slug),
      notice: t(folder.skill? ? "factorin_library.flash.folders.now_skill" : "factorin_library.flash.folders.now_folder", name: folder.name)
  rescue FolderManager::NotConvertibleError, ActiveRecord::RecordInvalid => e
    redirect_to library_root_path(current_library.slug), alert: e.message
  end

  # PATCH /folders/:id/git_sync — bring the mirror this folder belongs to up
  # to its ref. Queued, not waited for: a whole-repository mirror can take a
  # while, and the page shows the commit it reached when it is done.
  def git_sync
    mirror = @folder.enclosing_mirror
    raise ArgumentError, t("factorin_library.flash.folders.not_synced", name: @folder.name) unless mirror

    SyncFolderJob.perform_later(mirror.id, force: params[:force].present?)
    redirect_back_or_to folder_page_path, notice: t("factorin_library.flash.folders.sync_queued", name: mirror.name)
  rescue ArgumentError => e
    redirect_back_or_to folder_page_path, alert: e.message
  end

  # GET /folders/:id/restore(?at=…) — the time to put the folder back to,
  # and once one is chosen, what a restore to it would do. Nothing changes.
  def restore
    @at = restore_time
    @plan = FolderRestorer.plan(folder: @folder, at: @at, user: current_user) if @at
  rescue FolderRestorer::Error, MirrorReadOnly::Error => e
    @error = e.message
  end

  # GET /folders/:id/restore/diff?at=… — what a restore to the time would
  # change, as one diff over every file it touches, for the page's View
  # changes. Nothing changes.
  def restore_diff
    at = restore_time
    diff = FolderRestorer.plan(folder: @folder, at: at, user: current_user).patch if at
    render json: {diff: diff}
  rescue FolderRestorer::Error, MirrorReadOnly::Error => e
    render json: {diff: nil, unavailable: e.message}
  end

  # POST /folders/:id/restore — the restore the page above was confirmed
  # from, to the same time, and only while it is still the plan that page
  # showed (`plan`, its fingerprint): otherwise back to the page, which shows
  # the plan as it now is.
  def apply_restore
    plan = FolderRestorer.call(folder: @folder, at: restore_time, user: current_user, confirming: params[:plan].to_s)
    redirect_to folder_page_path, status: :see_other,
      notice: plan.empty? ? t("factorin_library.flash.folders.nothing_to_restore") : t("factorin_library.flash.folders.restored")
  rescue FolderRestorer::Error, MirrorReadOnly::Error, ContentItemRestorer::RollbackError, ActiveRecord::RecordInvalid => e
    redirect_to library_restore_folder_path(current_library.slug, id: @folder.id, at: params[:at]),
      status: :see_other, alert: e.message
  end

  def destroy
    FolderManager.archive!(folder_id: @folder.id, user: current_user, source: "editor")
    redirect_to library_root_path(current_library.slug),
      status: :see_other, notice: t("factorin_library.flash.folders.archived", name: @folder.name)
  rescue ActiveRecord::RecordInvalid => e
    redirect_to folder_page_path, status: :see_other, alert: e.record.errors.full_messages.to_sentence
  end

  private

  # Whether the form names a place for the folder other than its own (blank is
  # the library root).
  def moved_to?(attributes)
    attributes.key?(:folder_id) && attributes[:folder_id].to_s.presence != @folder.parent_id&.to_s
  end

  def require_restorable
    return if performed?

    render_not_found unless ContentAccess.for(current_user, @folder).allows?(:restore)
  end

  # The time a restore was asked for, in the zone the page names; nil for
  # none, or for one that does not parse.
  def restore_time
    Time.zone.parse(params[:at].to_s.strip)
  rescue ArgumentError
    nil
  end

  def render_folder_page(readonly:)
    @readonly = readonly
    @folder_form = FolderForm.new({}, folder: @folder)
    render :show
  end

  def folder_page_path
    LibraryPathBuilder.page_path(@folder.reload.path, library: current_library.slug)
  end

  # A folder is addressed two ways, and both are right for what they do. The
  # page uses its library path, because that is the address every link in the
  # library speaks. The tree's own verbs — move, convert, sync, delete — use the
  # id, because they act on a row from a menu and some of them move the path
  # out from under it.
  def set_folder
    raise ActiveRecord::RecordNotFound unless current_library

    @folder = if params[:slug].present?
      current_library.folders.active.find_by!("lower(path) = ?", params[:slug].to_s.downcase)
    else
      current_library.folders.active.find(params[:id])
    end
  rescue ActiveRecord::RecordNotFound
    # #show is an address, and there may be no library this person reaches
    # behind the slug at all — a 404, the way a missing attachment is.
    if action_name == "show"
      render_not_found
    else
      redirect_to not_found_redirect_path, alert: t("factorin_library.flash.folders.not_found")
    end
  end

  def folder_params
    # folder_id throughout: making a folder somewhere and moving one there are
    # the same question, asked by the same picker.
    params.fetch(:folder, {}).permit(:name, :folder_id, :license)
  end

  # What the mirror form may say about a repository — and only that form, and
  # only on create. There is no :id and no :_destroy because there is nothing
  # to update or detach: a folder either was made a mirror or was not. A host
  # adds fields of its own (#extra_git_source_attributes).
  GIT_SOURCE_PERMITTED = [:source_url, :source_path, :default_branch, :auto_sync].freeze

  # nil when the form had no git section, which is every folder form but one.
  def git_source_attributes
    attrs = params.dig(:folder, :git_source_attributes)
    return nil if attrs.blank? || attrs[:source_url].blank?

    attrs.permit(*GIT_SOURCE_PERMITTED, *extra_git_source_attributes).to_h.symbolize_keys.merge(source: "github")
  end

  # Whatever went wrong (an invalid name, a source the host refuses, a
  # repository that would not clone) the person gets the form they were on
  # back, with the message on it. The folder is unsaved either way: the create
  # and its source are one transaction, and the sync runs after it.
  def render_create_error(error, mirror:)
    raise error unless error.is_a?(ActiveRecord::RecordInvalid) || mirror

    @mode = mirror ? "mirror" : "create"
    set_editing_access
    @folder = current_library.folders.new(name: folder_params[:name], parent_id: folder_params[:folder_id].presence)
    @parent = @folder.parent
    @folder_form = FolderForm.new(folder_params.slice(:name, :folder_id))
    if error.is_a?(ActiveRecord::RecordInvalid) && error.record.is_a?(Folder)
      @folder.errors.copy!(error.record.errors)
    else
      @folder.errors.add(:base, error.message)
    end
    render :new, status: :unprocessable_content
  end

  # A mirror is empty until it is synced, and the sync is the point of making
  # one, so it happens here rather than being queued and wondered about. What
  # the person gets back is the folder with the repository already in it —
  # or the skill, when the repository was one skill at its root.
  def mirror_created(folder)
    FolderGitSyncer.sync!(folder)
    folder.reload

    return redirect_to skill_path(folder.to_facade), notice: t("factorin_library.flash.folders.skill_mirrored") if folder.skill?

    skills = Folder.active.skills.where(library: current_library).under_path(folder.path).count
    redirect_to LibraryPathBuilder.page_path(folder.path, library: current_library.slug),
      notice: t("factorin_library.flash.folders.mirrored", name: folder.name, url: folder.git_source.source_url, count: skills)
  end

  ActiveSupport.run_load_hooks(:folders_controller, self)
end
