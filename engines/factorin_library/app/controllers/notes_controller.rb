# A note's pages: reading it, and the writes a note does its own way (create,
# update, upload). Everything else a note shares with a prompt comes from
# ContentItemActions.
#
# A host adds to a save through the named calls ContentItemControl lists,
# answered by a module it includes through the :notes_controller load hook.
class NotesController < FactorinLibrary::ApplicationController
  include ContentItemControl
  include ContentItemUploading
  include ContentKindIndex
  include FolderDestination
  # After FolderDestination: ContentMoving overrides its default_destination_folder_id.
  include ContentMoving
  include ContentAccessControl
  include LibraryPaths
  include ContentItemActions

  # show, download, new, edit, destroy, accept and convert come from
  # ContentItemActions — a note and a prompt are the same row read two ways, so
  # their controllers share those actions. What is left here is what a note
  # does differently, which is create, update and upload.
  content_item_kind :note, form: NoteForm, serializer: NoteSerializer

  # The actions that answer for one record, and so for a member's role on it
  # (GrantScoped): a custom member reaches these and nothing else here, and a
  # write is open to anyone a grant lets write in the folder.
  # #index lists only the rows the person can open (ContentKindIndex).
  grant_scoped_reads :show, :download, :read, :index
  grant_scoped_writes :new, :create, :upload, :edit, :update, :destroy, :move, :convert, :accept

  # The library's notes, narrowed to what the person reaches.
  def index = render_content_index(:note, NoteIndex)

  def create
    @note = @content_item_record = NoteManager.create!(
      library: current_library,
      name: note_params[:name],
      user: current_user,
      **posted_body_attrs(note_params[:body]),
      folder: destination_folder
    )

    respond_to_create(@note)
  rescue => e
    log_and_report(e, action: "creation", redirect_url: new_note_path)
  end

  def update
    return keep_both(**posted_body_attrs(note_params[:body], @note)) if keeping_both?(note_params)

    opened_on!(@note.item, note_params)
    saving_content(@note.item) do
      NoteManager.update!(
        item_id: @note.id,
        user: current_user,
        name: note_params[:name],
        base_version: note_params[:base_version],
        **posted_body_attrs(note_params[:body], @note)
      )
    end
    move_to_selected_folder

    respond_to_update
  rescue VersionGuard::Stale => e
    respond_to_stale(e, note_params)
  rescue => e
    log_and_report(e, action: "update", redirect_url: edit_note_path(@note))
  end

  # Body params:
  #   files[]   — one or more uploaded markdown/text files (one note per file)
  #   folder_id — optional destination folder (blank = library root)
  #
  # As a synced drive's would: each file's YAML frontmatter is split off into
  # user_frontmatter and the name comes from the filename. Batch handling
  # lives in ContentItemUploading.
  def upload
    folder = destination_folder(params[:folder_id])

    import_uploaded_files(
      kind: "note",
      retry_path: new_note_path,
      index_path: notes_path,
      destination: ->(note) { note_path(note) }
    ) do |name:, body:, frontmatter:|
      # A `license:` key stays in the file's own frontmatter: a note has no
      # license field, it inherits the folder's.
      NoteManager.create!(
        library: current_library,
        name: name,
        user: current_user,
        body: body,
        user_frontmatter: frontmatter,
        folder: folder,
        source: "upload"
      )
    end
  end

  private

  def note_params
    params
      .fetch(:note, {})
      .permit(:name, :body, :folder_id, :base_version, :base_item_id, :keep_both, *extra_permitted_params)
  end

  ActiveSupport.run_load_hooks(:notes_controller, self)
end
