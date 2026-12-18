# What every content controller shares: loading an item by id inside the
# library in the URL, its page's address, a download, the toasts a drag and a
# refusal answer with, and the named calls a host answers.
#
# The named calls do nothing here. Each is where a host acts on a save, from a
# module it includes into the controller through the controller's load hook
# (:notes_controller and the rest); config/initializers/library_host.rb in a
# host says what it does there.
#
#   before_content_update(record)  ahead of the manager, on the row whose
#                                  metadata a host keeps beside the content
#   extra_permitted_params         the form's fields a host adds, permitted
#                                  beside the library's
#   extra_settings                 what a prompt carries besides its body and
#                                  schemas, handed to PromptManager
#   extra_requirements(item)       what a host's own pickers chose, written in
#                                  the same declaration as the skills
#                                  ({integrations: …}, RequirementsDeclarationWriter)
#   after_content_saved(record)    once the manager has saved
#   after_attachment_uploaded(attachment)
#                                  once an upload batch has stored a file as
#                                  an attachment (ContentItemUploading), for
#                                  each one it stored
#   upload_hint                    the note form's sentence on what a
#                                  dropped file becomes, for a host that
#                                  makes more of one than the library does
#   upload_notice                  what the note form draws under its
#                                  drop zone, for a host with something
#                                  to say about an upload; nil for nothing
#   extra_git_source_attributes    a new mirror's fields a host adds
#   extra_mirror_settings          the settings a host adds to a mirror's
#                                  page, permitted beside Sync nightly
#   apply_mirror_settings(mirror, settings)
#                                  saves a mirror's settings as its page's
#                                  form posted them; a host saves its own and
#                                  calls super, and refuses one with
#                                  MirrorSettingsRefused
module ContentItemControl
  extend ActiveSupport::Concern

  # A mirror's setting a host would not save (#apply_mirror_settings): its
  # message says why, and the page says it.
  class MirrorSettingsRefused < StandardError; end

  # What a mirror's page saves of its own (Mirrors::SettingsComponent).
  MIRROR_SETTINGS = %i[auto_sync].freeze

  included do
    # Sets both @content_item_facade and the instance variable
    # for the specific content item kind (e.g. @note, @prompt)
    def set_content_item_facade
      if params[:content_item_id].present?
        # An item addressed by id, of any kind.
        #
        # Scope to current_library. set_content_item_facade otherwise loads the
        # item by global id, so a member of one library could reach another
        # library's content by pairing their own library slug (which passes
        # set_library_context's membership check) with a foreign
        # content_item_id. current_library is always the membership-checked
        # library, and a legitimately generated URL always carries the owning
        # library's slug, so only cross-library id-swapping is rejected (as a
        # 404, which also avoids leaking the item's existence).
        content_item = ContentItem.active.find(params[:content_item_id])
        raise ActiveRecord::RecordNotFound unless content_item_in_current_library?(content_item)
        @content_item_facade = content_item.to_facade
        instance_variable_set("@#{content_item.kind}", @content_item_facade)
      end
    rescue ActiveRecord::RecordNotFound
      redirect_to not_found_redirect_path, alert: t("factorin_library.flash.content_item_control.not_found")
    end

    # Streams the item as a standalone .md file (user frontmatter + body),
    # the way every other surface serializes a content file.
    def send_markdown_download(facade)
      markdown = ContentItem::Frontmatter.render(
        user_frontmatter: facade.payload.fetch("user_frontmatter", {}),
        body: facade.body.to_s
      )
      filename = facade.name.to_s
      filename = "#{filename}.md" unless filename.downcase.end_with?(".md")
      send_data markdown,
        type: "text/markdown; charset=utf-8",
        disposition: "attachment",
        filename: filename
    end

    # The item's page, which is the library slug followed by its library path.
    # There is no per-kind branch to make: the kind is not part of the
    # address, so a note that becomes a prompt keeps the URL it had.
    def content_item_show_path(content_item_facade)
      item = content_item_facade.respond_to?(:item) ? content_item_facade.item : content_item_facade
      return not_found_redirect_path if item.path.blank?

      library_item_path(item.library&.slug || current_library.slug, item.path)
    end
    helper_method :content_item_show_path
    helper_method :upload_hint, :upload_notice
  end

  private

  # ── The named calls a host answers (see above) ──────────────────────────────

  def before_content_update(_record) = nil

  # A guarded save with what a host changes beside it (#before_content_update),
  # as one transaction: a save refused for being stale (VersionGuard::Stale)
  # takes the host's changes back with it, so a refusal changes nothing.
  def saving_content(record)
    ContentItem.transaction do
      before_content_update(record)
      yield
    end
  end

  def extra_permitted_params = []

  def extra_settings = {}

  def extra_requirements(_item) = {}

  def after_content_saved(_record) = nil

  def after_attachment_uploaded(_attachment) = nil

  def upload_hint = t("factorin_library.notes.upload_hint")

  def upload_notice = nil

  def extra_git_source_attributes = []

  def extra_mirror_settings = []

  def apply_mirror_settings(mirror, settings)
    mirror.git_source.update!(settings.slice(*MIRROR_SETTINGS))
  end

  # A mirror's settings, posted with its own page's form under `scope`
  # (Mirrors::SourceComponent in Edit mode): read and authorized before the
  # row is written, so a refusal writes nothing, and saved after it
  # (save_mirror_settings). Nothing for a folder that is not a mirror, or a
  # form that posted none.
  #
  # A setting is the mirror's, not its content's: it is changed by a library
  # role that edits (Mirrors::SourceComponent#settings_editable?), never by a
  # grant on a folder inside, which may rename what it reaches but not change
  # how the repository is read. A grant's save that changes a setting is
  # refused; one that posts them as they are saves the rest.
  def mirror_settings(folder, scope)
    attrs = params.dig(scope, :git_source_attributes)
    return {} unless folder.mirror? && attrs.respond_to?(:permit)

    settings = attrs.permit(*MIRROR_SETTINGS, *extra_mirror_settings).to_h.symbolize_keys
    return settings if settings.empty? || LibraryRole.for(current_user, current_library)&.permits?(:edit)
    return {} unless mirror_settings_change?(folder.git_source, settings)

    raise MirrorSettingsRefused, t("factorin_library.flash.folders.mirror_settings_refused")
  end

  def save_mirror_settings(folder, settings)
    apply_mirror_settings(folder, settings) if settings.any?
  end

  def mirror_settings_change?(git_source, settings)
    settings.any? { |column, value| git_source[column] != ActiveModel::Type::Boolean.new.cast(value) }
  end

  # True when content_item belongs to current_library. Used to scope global-id
  # content item lookups to the library in the URL so cross-library access is
  # rejected.
  def content_item_in_current_library?(content_item)
    return false unless current_library

    content_item.library_id == current_library.id
  end

  # Renders a Turbo Stream toast after a successful move.
  # The sidebar refresh is the service's announcement (LibraryChanges, LibraryTreeBroadcaster).
  #
  # `moved_from` / `moved_to` are the row's page address before and after, and
  # they are headers rather than markup because what they change is the address
  # bar, which no stream action reaches. A move changes a path, and the person
  # may be standing on it: the page they are reading is still the right page,
  # at a new address. Without the rewrite (droppable_controller#followMove) the
  # location keeps naming a path that no longer resolves — and the sidebar,
  # which marks "you are here" by matching the location against the tree's own
  # links (sidebar_nav#_updateActive), then finds nothing to mark and leaves
  # every ancestor folder shut.
  def render_move_turbo_stream(message:, moved_from: nil, moved_to: nil)
    if moved_from.present? && moved_to.present? && moved_from != moved_to
      response.set_header("X-Moved-From", moved_from)
      response.set_header("X-Moved-To", moved_to)
    end

    render turbo_stream: [
      turbo_stream.prepend("toasts", Ui::ToastComponent.new(message: message, type: :notice))
    ]
  end

  # The page a library row is read at. Takes the row itself — anything with a
  # `path` — or an assembled path string.
  def library_page_path_for(node)
    LibraryPathBuilder.page_path(node, library: current_library&.slug)
  end

  # The page that row will be read at once it sits in `folder`: the folder's
  # path plus the row's name, which is how a path is arrived at here — the
  # folder holds it and the row contributes its name. A nil folder is the
  # library root. Answered from the destination rather than by re-reading the
  # row, whose own `path` still names the folder it has just left.
  def library_page_path_in(folder, name)
    library_page_path_for([folder&.path, name].compact_blank.join("/"))
  end

  def render_error_turbo_stream(message:)
    render turbo_stream: [
      turbo_stream.prepend("toasts", Ui::ToastComponent.new(message: message, type: :alert))
    ], status: 422 # Non-2XX requires special handling; not necessary but correct
  end
end
