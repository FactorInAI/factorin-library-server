# Every attachment has an edit page. What differs is how its bytes are edited:
# text opens in an editor, and anything else is replaced whole by dropping a
# file on it. Name, license and version history are the same for both, because
# they are facts about a file rather than about its bytes.
#
# Nothing here is public, and every action answers for one record
# (GrantScoped): #index lists only what the person can open, #show and
# #download ask ContentAccess, which answers 404 unless the member's library
# role or a LibraryGrant on an enclosing folder reads the file, and a write
# asks the same of the file or of the folder it is going into.
#
# #new is an upload form rather than a chooser, because there is nothing to
# choose: you cannot type an attachment into existence the way you can a note.
#
# A host adds to a save through the named calls ContentItemControl lists,
# answered by a module it includes through the :attachments_controller load
# hook.
class AttachmentsController < FactorinLibrary::ApplicationController
  include FolderDestination
  # After FolderDestination: ContentMoving overrides its default_destination_folder_id.
  include ContentMoving
  include ContentItemControl
  include ContentAccessControl
  include LibraryPaths
  include ContentItemUploading
  include ContentKindIndex
  include StaleSaves

  before_action :set_attachment, only: [:show, :download, :edit, :update, :move, :destroy]
  # The actions that answer for one record, and so for a member's role on it
  # (GrantScoped): a custom member reaches these and nothing else here, and a
  # write is open to anyone a grant lets write in the folder.
  grant_scoped_reads :show, :download, :index
  grant_scoped_writes :new, :create, :edit, :update, :move, :destroy

  # The library page's "View all", as for every other kind.
  def index = render_content_index(:attachment, AttachmentIndex)

  def new
    set_editing_access
    @folder_id = params[:folder_id]
    @folder_options = library_folder_options
    @destination_path = destination_path
  end

  # Goes through the same importer the note form uses, so both forms apply one
  # rule: markdown becomes a note, everything else becomes an attachment. Which
  # form you happened to open does not decide what a file is — dropping a .md
  # here makes a note, and dropping a .py on the note form makes an attachment.
  def create
    import_uploaded_files(
      kind: "note",
      retry_path: new_attachment_path(folder_id: params[:folder_id]),
      index_path: library_root_path(current_library.slug),
      destination: ->(note) { note_path(note) }
    ) do |name:, body:, frontmatter:|
      NoteManager.create!(
        library: current_library,
        name: name,
        user: current_user,
        body: body,
        # Said rather than defaulted: the upload form posts folder_id flat, and
        # ContentMoving's default reads the nested one the edit form submits.
        folder: destination_folder(params[:folder_id]),
        user_frontmatter: frontmatter,
        source: "upload"
      )
    end
  end

  # The file, looked at: the file viewer, inside the same tabbed page a note
  # or prompt gets (File | Version history, and whatever tabs a host adds).
  def show
    return unless set_content_access(@attachment)

    @attachment_form = AttachmentForm.new({}, attachment: @attachment)

    # Text is read as text so the viewer can render it; binary returns nil
    # and takes the image/PDF branch off its download URL instead.
    @file_content = @attachment.text

    # Opens in :preview: a file with a rendering of its own (HTML, CSV, a
    # notebook) is shown rendered first, and source is one click away. Text
    # with no separate rendering (code, plain text) is held in :view by the
    # viewer itself (FilePreviewHelper::VIEW_ONLY_TYPES), and bytes with no
    # source (image, PDF) in :preview.
    @mode = (@file_content && params[:mode]&.to_sym) || :preview
  end

  # Bytes go S3 → browser wherever object storage is configured; the fallback
  # streams them through Rails so dev and test work without a bucket.
  #
  # `download=true` asks for a save; without it the bytes are served inline,
  # which is what the <img> and <iframe> in the preview need.
  def download
    return unless set_content_access(@attachment)

    save = ActiveModel::Type::Boolean.new.cast(params[:download])

    # A preview asks for no Content-Disposition at all, which lets a store
    # hand out a URL a cache can serve: a per-request disposition would have
    # to be signed into every URL. Nothing is lost, since every object is
    # stored with its real Content-Type, so a browser renders it inline on its
    # own. Only a deliberate save needs the header, and that is a rare click
    # rather than the hot path.
    url_disposition = save ? %(attachment; filename="#{@attachment.name}") : nil

    if (url = @attachment.download_url(expires_in: 300, disposition: url_disposition))
      redirect_to url, allow_other_host: true
    else
      sandbox_inline_bytes unless save
      send_data @attachment.body, filename: @attachment.name,
        type: @attachment.content_type, disposition: save ? "attachment" : "inline"
    end
  end

  # Every attachment has an edit page. A PNG has no *body* to edit, but it has a
  # name and a license like everything else in the library, and this page is
  # where they are changed.
  #
  # What differs by kind of bytes is the panel, not the page: text opens in the
  # editor, anything else shows the preview and carries no body field at all.
  # ContentItems::PageComponent#editable_as_text? draws that line.
  def edit
    return head :forbidden unless content_item_in_current_library?(@attachment)

    set_editing_access(@attachment)
    @attachment_form = AttachmentForm.new({}, attachment: @attachment)
    # The preview needs the same two values #show computes, or the panel renders
    # "cannot be previewed" over a file that previews perfectly well.
    @file_content = @attachment.text
    @mode = @file_content ? :view : :preview
  end

  # A new version, the same way a re-upload makes one. The bytes arrive one of
  # two ways and it makes no difference which: a textarea for a file that is
  # text, a dropped file for one that is not. Name and license ride along on
  # the same submit, the way a note's update does — so replacing a file and
  # renaming it is one version, not two.
  #
  # source "editor" never coalesces, which is the point: every deliberate save
  # mints a version at its own storage key, so the bytes it replaced stay
  # addressable and rollback brings them back.
  def update
    return head :forbidden unless content_item_in_current_library?(@attachment)

    bytes = replacement_bytes(attachment_params)
    return keep_both(bytes) if keeping_both?(attachment_params)

    opened_on!(@attachment.item, attachment_params)
    saving_content(@attachment.item) do
      AttachmentManager.update!(
        item_id: @attachment.item.id,
        user: current_user,
        name: attachment_params[:name],
        io: bytes[:io],
        byte_size: bytes[:byte_size],
        content_type: bytes[:content_type],
        source: "editor",
        base_version: attachment_params[:base_version]
      )
    end
    move_to_selected_folder
    @attachment = Attachment.load(@attachment.item.id)
    navigate_or_redirect(attachment_path(@attachment), notice: t("factorin_library.flash.attachments.saved", name: @attachment.name))
  rescue VersionGuard::Stale => e
    respond_to_stale(e)
  rescue AttachmentManager::TooLargeError, ActiveRecord::RecordInvalid => e
    navigate_or_redirect(edit_attachment_path(@attachment), alert: e.message)
  end

  def destroy
    return head :forbidden unless content_item_in_current_library?(@attachment)

    AttachmentManager.archive!(item_id: @attachment.id, user: current_user, source: "editor")
    redirect_to not_found_redirect_path, status: :see_other, notice: t("factorin_library.flash.attachments.deleted", name: @attachment.name)
  end

  private

  # Bytes served inline from this origin — an inline-stored file, and every
  # file where object storage is unconfigured — run as a page in an opaque
  # origin, the way the preview's iframe runs them. Without it, "View in
  # browser" on an HTML file would hand the file's scripts this app's cookies.
  # Scripts still run; same-origin is what is withheld. A PDF is exempt:
  # Chrome's reader refuses a sandboxed document, and a PDF has no script that
  # can reach the page.
  def sandbox_inline_bytes
    return if @attachment.content_type == "application/pdf"

    response.set_header("Content-Security-Policy", "sandbox allow-scripts allow-popups allow-forms")
  end

  def attachment_params
    params.fetch(:attachment, {}).permit(:name, :body, :file, :folder_id, :base_version, :base_item_id, :keep_both, *extra_permitted_params)
  end

  # A save over a newer version (StaleSaves). Text comes back in the editor
  # with the notice, whatever the newer version is: the page draws the editor
  # for a posted draft (ContentItems::PageComponent#editable_as_text?) and
  # reads none of the newer bytes to draw it, so they are not fetched here:
  # a store that is not answering is no reason to lose the draft, and "View
  # changes" asks for them when the person does. A dropped file cannot be
  # handed back to a form, and is still where it was dropped from, so that
  # save is refused in a line.
  def respond_to_stale(error)
    if attachment_params[:body].nil?
      version = error.current_version
      return navigate_or_redirect(edit_attachment_path(@attachment),
        alert: t("factorin_library.flash.stale_saves.dropped_file", name: @attachment.name, version: version.version_number))
    end

    render_stale_edit(error) do
      set_editing_access(@attachment)
      @attachment_form = AttachmentForm.new(attachment_params, attachment: @attachment)
      @mode = :preview
    end
  end

  # "Keep both": the bytes the person posted become a new attachment beside
  # the one that changed, which is left as it is.
  def keep_both(bytes)
    raise ArgumentError, t("factorin_library.flash.attachments.nothing_to_keep") if bytes[:io].nil?

    copy = AttachmentManager.create!(
      library: current_library, name: copy_name_for(@attachment.item), user: current_user,
      folder: @attachment.item.folder, **bytes
    )
    navigate_or_redirect(attachment_path(copy), notice: t("factorin_library.flash.stale_saves.saved_as", name: copy.name))
  rescue ArgumentError, AttachmentManager::TooLargeError, ActiveRecord::RecordInvalid => e
    navigate_or_redirect(edit_attachment_path(@attachment), alert: e.message)
  end

  # ContentMoving's two hooks: an attachment moves the way a note does, through
  # its own manager, and lives where its row says.
  def move_service = AttachmentManager

  def current_folder_id = @attachment.item.folder_id

  # Where the next version's bytes come from, if anywhere. An empty file field
  # posts an empty string rather than nothing, so a dropped file is recognized
  # by being one — not by the parameter being present.
  #
  # The file's own name is discarded. Replacing a file is not renaming it: the
  # name is whatever the Name field says, and every link, path and drive
  # listing pointing at this file keeps working across the replacement.
  def replacement_bytes(submitted)
    file = submitted[:file]
    if file.respond_to?(:tempfile)
      return {io: file.tempfile, byte_size: file.size, content_type: file.content_type}
    end

    body = submitted[:body]
    return {io: nil, byte_size: nil, content_type: nil} if body.nil?

    {io: StringIO.new(body.to_s), byte_size: body.to_s.bytesize,
     content_type: posted_text_content_type}
  end

  # The type the editor's text is stored under: the file's as the form was
  # opened on it. The file may have been replaced with something that is not
  # text since, and what was typed is still the text it was ("Keep both").
  def posted_text_content_type
    number = attachment_params[:base_version].to_s[/\A\d+\z/]
    opened = @attachment.item.content_versions.find_by(version_number: number) if number
    opened&.payload&.dig("file", "content_type").presence || @attachment.content_type
  end

  def set_attachment
    # The slug may name no library this person reaches, so there may be none
    # behind it at all.
    raise ActiveRecord::RecordNotFound unless current_library

    @attachment = Attachment.load_by_scope!(library: current_library, path: params[:slug])
  rescue ActiveRecord::RecordNotFound
    if action_name == "show"
      render_not_found
    else
      redirect_to not_found_redirect_path, alert: t("factorin_library.flash.attachments.not_found")
    end
  end

  ActiveSupport.run_load_hooks(:attachments_controller, self)
end
