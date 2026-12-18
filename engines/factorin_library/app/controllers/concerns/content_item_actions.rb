# frozen_string_literal: true

# The actions every content-item controller has, written once.
#
# A note and a prompt are the same row read two ways (see AGENTS.md, "Content
# Model"), so their controllers share one set of actions: a duplicated method
# is a place to fix a bug once and miss it once.
#
# What varies per kind is already declared in one place: ContentKind knows the
# facade and the manager. What is left is the form class, the serializer and
# the word a message calls the thing, so a controller declares those and
# inherits the rest:
#
#   class NotesController < FactorinLibrary::ApplicationController
#     include ContentItemActions
#     content_item_kind :note, form: NoteForm, serializer: NoteSerializer
#   end
#
# The address is not a variation. Every item's page is its library slug plus
# its own library path (LibraryPaths#library_path), so a note and a prompt
# resolve theirs the same way — `note_path` and `prompt_path` are two names
# for one call.
#
# A controller overrides any action it genuinely does differently. PromptsController
# overrides #create and #update, because a prompt carries schemas and skill
# requirements that a note has nothing like; it keeps the other seven.
#
# A host adds an action of its own on one item (a verb it adds to
# LibraryController::MODES) to .host_member_actions, through the
# :content_item_actions load hook, so the item is loaded for it too.
module ContentItemActions
  extend ActiveSupport::Concern

  # The member actions a host adds, loaded like the library's own.
  mattr_accessor :host_member_actions, default: [].freeze, instance_accessor: false

  class_methods do
    # Declares which kind this controller serves, and the two classes
    # ContentKind does not know about.
    def content_item_kind(kind, form:, serializer: nil)
      @content_item_kind = kind.to_s
      @content_item_form_class = form
      @content_item_serializer_class = serializer

      before_action :set_content_item_record, only: content_item_member_actions
    end

    def content_item_kind_name = @content_item_kind

    def content_item_form_class = @content_item_form_class

    def content_item_serializer_class = @content_item_serializer_class

    # Every action that works on one existing item.
    def content_item_member_actions
      %i[show download read edit update destroy move convert accept] + ContentItemActions.host_member_actions
    end
  end

  included do
    include StaleSaves

    # The facade is exposed under its kind's own name as well — @note, @prompt —
    # because that is what the views and the form components are written
    # against, and renaming those is a different piece of work.
    attr_reader :content_item_record
  end

  # GET the item's page.
  def show
    return unless set_content_access(content_item_record)

    respond_to do |format|
      format.html do
        assign_form(content_item_form_class.new({}, form_key => content_item_record))
        render :show, status: :ok
      end
      format.json { render json: content_item_serializer_class.new(content_item_record).as_json, status: :ok }
    end
  end

  # GET the item's bytes as a standalone .md file. A prompt with ?bundle=1
  # downloads as a dependency bundle instead: the prompt and every skill it
  # requires, in one ZIP (DependencyBundleExporter).
  def download
    return unless set_content_access(content_item_record)

    item = content_item_record.respond_to?(:item) ? content_item_record.item : content_item_record
    if params[:bundle].present? && item.kind == Prompt.kind
      send_data DependencyBundleExporter.call(root: item, user: current_user).zip,
        type: "application/zip", disposition: "attachment", filename: "#{File.basename(item.name, ".*")}.zip"
    else
      send_markdown_download(content_item_record)
    end
  end

  # GET the item on a page of its own: frontmatter and body in the app's prose
  # type and nothing else, for "View in browser". ?print=1 is "Print", the
  # same page asking the browser to print it.
  def read
    return unless set_content_access(content_item_record)

    @content_item = content_item_record
    render "content_items/read", layout: false
  end

  # Which tab of the form to open, from ?form= — the verb is already spoken for
  # by ?mode=new, which is how this action was reached:
  #   nil       — chooser: pick "Create one" or "Upload some"
  #   "create"  — the standard new form
  #   "upload"  — the multi-file upload form with a folder picker
  def new
    set_editing_access
    @mode = params[:form].to_s.presence
    assign_form(content_item_form_class.new({folder_id: params[:folder_id]}))
    @folder_options = library_folder_options
    @destination_path = destination_path
  end

  def edit
    set_editing_access(content_item_record)
    assign_form(content_item_form_class.new({}, form_key => content_item_record))
  end

  def destroy
    folder = content_item_record.folder
    content_kind.manager_class.archive!(item_id: content_item_record.id, user: current_user, source: "editor")
    respond_to do |format|
      format.html do
        # Deliberately not redirect_back_or_to, which would send every delete
        # to a 404 and Turbo to "Content missing": the page you delete from IS
        # the item's own page, so "back" is the thing that no longer exists, and
        # the fallback only applies when there is no Referer at all. The folder
        # that held it is where a person was working.
        redirect_to folder_page_after_archive(folder), status: :see_other,
          notice: t("factorin_library.flash.content_item_actions.archived", kind: kind_label)
      end
      format.json { head :no_content }
    end
  end

  # Clears the mark an agent's edit carries. The version stays; what changes is
  # that somebody has now looked at it.
  def accept
    ContentItemAcceptor.accept!(item_id: content_item_record.item.id, user: current_user)
    redirect_to library_path(content_item_record), notice: t("factorin_library.flash.content_item_actions.accepted")
  rescue ContentItemAcceptor::NotAwaitingAcceptance => e
    redirect_to library_path(content_item_record), alert: e.message
  end

  # note ↔ prompt. A kind update plus an index rebuild, reversible by design.
  def convert
    facade = ContentItemConverter.convert!(item_id: content_item_record.item.id, to_kind: params[:kind], user: current_user)
    redirect_to content_item_show_path(facade),
      notice: t("factorin_library.flash.content_item_actions.converted", kind: ContentItem.kind_label(facade.item.kind).downcase)
  rescue ContentItemConverter::NotConvertibleError, ArgumentError => e
    redirect_to library_path(content_item_record), alert: e.message
  end

  private

  # The editor's text as the file's two halves. The editor never shows
  # frontmatter (ContentItemFacade#editable_body), so what the file carries
  # is kept, a block still at the top of the old body moves out of it, and a
  # block typed at the top of the editor is frontmatter too, over what was
  # there. Empty when the form posted no body.
  def posted_body_attrs(posted, facade = nil)
    return {} if posted.nil?

    parsed = ContentItem::Frontmatter.parse(posted)
    {body: parsed[:body], user_frontmatter: (facade&.frontmatter || {}).deep_merge(parsed[:user_frontmatter])}
  end

  # ── What the kind supplies ──────────────────────────────────────────────────

  def content_kind = ContentKind[self.class.content_item_kind_name]

  def kind_name = self.class.content_item_kind_name

  def kind_label = ContentItem.kind_label(kind_name)

  def content_item_form_class = self.class.content_item_form_class

  def content_item_serializer_class = self.class.content_item_serializer_class

  def form_key = kind_name.to_sym

  # The form and the record under the names the views already use: @note and
  # @note_form, @prompt and @prompt_form.
  def assign_form(form)
    instance_variable_set(:"@#{kind_name}_form", form)
  end

  def set_content_item_record
    @content_item_record = content_kind.facade_class.load_by_scope!(library: current_library, path: params[:slug])
    instance_variable_set(:"@#{kind_name}", @content_item_record)
  rescue ActiveRecord::RecordNotFound
    # A show renders the 404 page; anything else sends the person back to the
    # library with a word about what was missing.
    if action_name == "show"
      render_not_found
    else
      redirect_to not_found_redirect_path, alert: t("factorin_library.flash.content_item_actions.not_found", kind: kind_label)
    end
  end

  # Where a delete lands: the folder that held the item, or the library root
  # for an item that sat at the root (page_path answers nil for no path).
  def folder_page_after_archive(folder)
    LibraryPathBuilder.page_path(folder&.path, library: current_library.slug) ||
      not_found_redirect_path
  end

  # ── What create and update share ────────────────────────────────────────────

  # The form posts from inside a Turbo frame (the "new" interstitial), so a
  # plain redirect would load the new page *into that frame* and leave the
  # address bar on ?mode=new — from where "Run AI" and every other relative
  # action 404s. navigate_or_redirect is how the folder and skill-file forms
  # already handle this: a navigate_frame stream that moves the whole page.
  def respond_to_create(facade)
    return render(:show, status: :created) if request.format.json?

    navigate_or_redirect(library_path(facade), notice: t("factorin_library.flash.content_item_actions.created", kind: kind_label))
  end

  # Reloads the facade first, so the path reflects any rename or move and the
  # person lands on the canonical URL rather than the one they came from.
  # navigate_or_redirect, as FoldersController#update does: a plain redirect
  # from inside the form's Turbo frame would leave the address bar on the old
  # name, and every relative link around the item (sidebar, path bar) would 404.
  def respond_to_update
    @content_item_record = content_kind.facade_class.load(content_item_record.id)
    instance_variable_set(:"@#{kind_name}", @content_item_record)

    navigate_or_redirect(library_path(content_item_record), notice: t("factorin_library.flash.content_item_actions.updated", kind: kind_label))
  end

  # A save over a newer version (StaleSaves): the edit page again, holding
  # what was posted.
  def respond_to_stale(error, posted)
    render_stale_edit(error) do
      set_editing_access(content_item_record)
      assign_form(content_item_form_class.new(posted, form_key => content_item_record))
    end
  end

  # "Keep both": what the person typed becomes a new file of this kind beside
  # the one that changed, made the way any new one is, and the one that
  # changed is left as it is. The block is handed the copy, for what a kind
  # writes after its own save.
  def keep_both(**attrs)
    item = content_item_record.item
    copy = content_kind.manager_class.create!(
      library: current_library, name: copy_name_for(item), user: current_user, folder: item.folder, **attrs
    )
    yield copy if block_given?
    navigate_or_redirect(library_path(copy), notice: t("factorin_library.flash.stale_saves.saved_as", name: copy.name))
  rescue => e
    log_and_report(e, action: "copy", redirect_url: library_path(content_item_record, mode: :edit))
  end

  def log_and_report(error, action:, redirect_url:)
    Rails.logger.error("#{kind_label} #{action} failed: #{error.message}")
    respond_with_service_error(error, redirect_url: redirect_url)
  end

  # ── What ContentMoving asks of us ───────────────────────────────────────────

  def move_service = content_kind.manager_class

  def current_folder_id = content_item_record.item.folder_id

  ActiveSupport.run_load_hooks(:content_item_actions, self)
end
