# The library, addressed. `/:library_slug` is its root and `/:library_slug/*path`
# is one node in it — a note, a prompt, an attachment, a skill, a file inside a
# skill — and this serves both, because they are the same question asked with
# and without a path.
#
# A node's own library path is its URL, with no kind in front. That is already
# the address ContentLinkResolver and every other surface use, and making it
# the page URL too is what lets `[b](b.md)` beside
# `a.md` resolve in the browser whatever kind b.md turns out to be. A kind is a
# filter over the root and a thing you can make there, never a place, so the
# forms and the pickers' search hang off the root with ?kind= instead.
#
# Nothing renders here: this resolves what was asked for and hands the request
# to the controller that already draws or changes it, rewriting the glob into
# the :slug (and :file_path) those actions expect. Handing it over rather than
# redirecting is the point — the library path stays in the address bar, which is
# what every relative href in the page is resolved against.
#
# The root and the node deliberately share no action name: url_for has to tell
# from the action alone which of this controller's routes to regenerate, and the
# canonical link in <head> is built that way.
#
# A host adds a verb of its own to a node (MODES) through the
# :library_controller load hook, with .add_mode, and serves it from the
# per-kind controller it lands on.
class LibraryController < FactorinLibrary::ApplicationController
  # Every POST, PATCH, PUT and DELETE the router has no other name for lands
  # here, so this is where scanners arrive — /wp/xmlrpc.php, /v1/graphql — and
  # with no session they carry no token: the forgery check would report each
  # as an error before anything said "sign in". A forged request is one that
  # rides someone's session; with no session there is nothing to ride, and
  # require_authentication turns the request away. A signed-in one is checked
  # here and again by the controller it is handed to.
  skip_forgery_protection only: :act, unless: :authenticated?

  # What a request may ask of a node, by method. The verb rides in ?mode=
  # rather than in the path, so a file may be named "edit" without the router
  # having to guess whether `docs/edit` means a folder named edit or editing
  # `docs`.
  #
  # A mode names an action, not a kind's capability: an attachment has no
  # editor, and #dispatchable? is what turns that into a 404 rather than this
  # table.
  MODES = {
    "GET" => {
      nil => :show, "show" => :show, "edit" => :edit, "download" => :download,
      # A note or prompt on a page of its own, to read or print (ContentItemActions#read).
      "read" => :read,
      "new_file" => :new,
      # A page of the node's history, drawn into its tab's frame (#dispatch_history).
      "history" => :history,
      # The file viewer asks for a preview or the raw bytes of the same page and
      # says so in this same parameter, which is where that vocabulary lives.
      # Both are the show action, reading ?mode= for itself.
      "view" => :show, "preview" => :show
    },
    "POST" => {
      "create_file" => :create, "upload_file" => :upload,
      # Whole-skill rollback; the target rides in ?version_number=.
      "rollback_version" => :rollback_version
    },
    "PATCH" => {
      nil => :update, "move" => :move,
      "convert" => :convert, "accept" => :accept, "git_sync" => :git_sync
    },
    "PUT" => {nil => :update},
    "DELETE" => {nil => :destroy, "destroy_directory" => :destroy_directory}
  }.freeze

  # The modes a host adds to MODES, by method, through .add_mode.
  class_attribute :host_modes, default: {}.freeze, instance_writer: false

  # A verb of a host's own on a node: `mode` under `method` is `action` on
  # whichever per-kind controller the path resolves to, which answers it only
  # if it implements it (#dispatchable?).
  def self.add_mode(method, mode, action)
    self.host_modes = host_modes.merge(method => host_modes.fetch(method, {}).merge(mode => action).freeze).freeze
  end

  # What `method` may ask of a node: the library's modes and its host's.
  def self.modes_for(method) = MODES.fetch(method, {}).merge(host_modes.fetch(method, {}))

  # Making a file inside a skill still names the skill — the file does not exist
  # yet and the skill is where it is going — but it names it by the skill's own
  # address, like everything else. These are the modes that mean "a file in
  # here", and they are SkillFilesController's even though the path resolves to
  # the skill.
  SKILL_FILE_MODES = %w[new_file create_file upload_file].freeze

  # And what the root answers, by the same rule. A kind narrows a verb (make
  # one, search for one) and is no page of its own. Making a thing, searching for
  # one and uploading a batch are verbs on the library, so they are modes on its
  # address rather than names claimed beside it — which is what leaves a person
  # free to have a folder called "new" or "search".
  #
  # The form these open picks its own tab with ?form=, not ?mode=: the verb here
  # is "new", and which tab of the new form you land on is the form's business.
  ROOT_MODES = {
    "GET" => {nil => :index, "new" => :new, "search" => :search, "activity" => :activity, "visualize" => :visualize},
    "POST" => {nil => :create, "upload" => :upload}
  }.freeze

  # What the root answers about the library as a whole, as
  # LibraryRootController's own actions. Search is a person's page, where a
  # kind is a filter; the pickers ask a kind's controller for it as JSON. The
  # plate is a picture of the whole library.
  LIBRARY_ACTIONS = {index: :show, activity: :activity, search: :search, visualize: :visualize}.freeze

  # ── The root ─────────────────────────────────────────────────────────────
  #
  # Two actions, one per method, and they keep their own names: url_for has to
  # tell the root's routes from the node's when a page rebuilds its own URL.

  def index = dispatch_root

  # Making one is a POST to the root, because it lands a thing in it.
  def create = dispatch_root

  # ── One node in it ───────────────────────────────────────────────────────

  def show = dispatch_node

  # Every method other than GET. One entry point, because what a request does
  # is the mode's business and not the route's.
  def act = dispatch_node

  private

  # Which controller a path-addressed request lands in is not known until the
  # path is resolved, so every action here finds the library for any member
  # and #member_may_ask? stands in for the gate LibraryContext would have
  # applied: a custom member is handed only to an action its controller has
  # declared as answering for one record (GrantScoped), and that controller
  # asks ContentAccess from there. Anything else is the 404 a missing path
  # gets, so the two cannot be told apart.
  def grant_scoped_action? = true

  # Whether this viewer may be handed to `action` on `controller_class` at all.
  # A member whose role reaches the whole library always; a custom member only
  # where that controller declared the action. It opens nothing on its own —
  # the receiving controller still asks ContentAccess about the record — and
  # it fails closed: an action nobody declared is a library-wide role's.
  def member_may_ask?(controller_class, action)
    return false unless current_library_member?
    return true if current_library_whole?

    controller_class.grant_scoped_actions.include?(action.to_s)
  end

  # A library path is an address, not a page: one naming no library this viewer
  # can reach is missing, whatever the verb. The inherited redirect would make
  # a PATCH to a path nobody owns read as a successful trip to the dashboard.
  def library_from_slug_missing
    render_not_found
  end

  def dispatch_root
    action = ROOT_MODES.dig(request.request_method, params[:mode].presence)
    return render_not_found unless action

    library_action = LIBRARY_ACTIONS[action] if library_wide?(action)
    if library_action
      return render_not_found unless member_may_ask?(LibraryRootController, library_action)

      return dispatch_to(LibraryRootController, library_action)
    end

    dispatch_kind(action)
  end

  # Asked of the library as a whole rather than of one kind's controller: any
  # verb with no kind, and a person's search with or without one.
  def library_wide?(action)
    params[:kind].blank? || (action == :search && !request.format.json?)
  end

  def dispatch_kind(action)
    controller_class = controller_for_kind(params[:kind])
    return render_not_found unless dispatchable?(controller_class, action)
    return render_not_found unless member_may_ask?(controller_class, action)

    dispatch_to(controller_class, action)
  end

  def dispatch_node
    action = self.class.modes_for(request.request_method)[params[:mode].presence]
    return render_not_found unless action && current_library

    result = attachment_behind_skill_file(resolve(params[:path], action), action)
    followed = result.nil? && follow_link(action)
    return redirect_to(followed, allow_other_host: false) if followed
    return dispatch_history(result) if action == :history

    controller_class = result && controller_for_node(result[:kind])
    controller_class = SkillFilesController if result && making_a_file_in_a_skill?(result)
    return render_not_found unless dispatchable?(controller_class, action)
    return render_not_found unless member_may_ask?(controller_class, action)

    dispatch_to(controller_class, action, glob_params_for(result))
  end

  # A history is asked of the node's own address, like every other verb, so
  # no name beside the glob is claimed for it: a skill's is the skill's as a
  # unit (SkillVersionsController), and any file's, a skill's SKILL.md
  # included, is the item's (ContentItemVersionsController). A folder has none.
  def dispatch_history(result)
    controller_class, handle = history_of(result)
    return render_not_found unless controller_class && member_may_ask?(controller_class, :index)

    dispatch_to(controller_class, :index, handle)
  end

  def history_of(result)
    case result&.dig(:kind)
    when "skill" then [SkillVersionsController, {folder_id: result[:folder].id}]
    when "note", "prompt", "attachment", "skill_file"
      item = result[:content_item]
      item && [ContentItemVersionsController, {content_item_id: item.id}]
    end
  end

  # The actions a link is followed to: reading the file, and an image's bytes.
  FOLLOWED = %i[show download].freeze

  # Where a link the browser could only guess at leads, when its guess found
  # nothing (codemirror_editor_controller's libraryUrl): the browser asks for
  # the standard reading and names the file the link is written in (?from=)
  # and the link (?link=), and the resolver reads it from there with its
  # fallbacks, as every other surface does. Only from a file the reader can
  # read, to one they can read, so a redirect never shows a path they could
  # not open. nil where it leads nowhere, which is the 404 it was.
  def follow_link(action)
    return unless FOLLOWED.include?(action) && params[:from].present? && params[:link].present?

    origin = ContentLinkResolver.lookup_path(library: current_library, path: params[:from].to_s)&.dig(:content_item)
    return unless origin && ContentAccess.for(current_user, origin).viewable?

    result = ContentLinkResolver.lookup(origin: origin, link_target_path: params[:link].to_s)
    return unless ContentAccess.link_viewable?(current_user, result)

    node = result[:content_item] || result[:folder]
    LibraryPathBuilder.page_path(node, library: current_library, mode: (action == :download) ? :download : nil)
  end

  # The same left-to-right walk the resolver uses. The one addition
  # is the directory inside a skill: the resolver answers with the folder, and
  # deleting a directory is asked of the skill rather than of the folder row.
  def resolve(path, action)
    return skill_directory_at(path) if action == :destroy_directory

    file_behind_skill_alias(
      ContentLinkResolver.lookup_path(library: current_library, path: path), path
    )
  end

  # The resolver reads `<skill>/SKILL.md` as the skill itself, because that is
  # what a link to it means. A *page* is not a link: SKILL.md is a file in the
  # skill and has its own page like every other file in it, and the skill is
  # addressed by its folder, which is its own path. Reading, editing and
  # deleting that path all mean the file.
  def file_behind_skill_alias(result, path)
    return result unless result && result[:kind] == "skill"

    item = ContentItem.active.find_by_path(current_library, path)
    return result unless item

    folder = result[:folder]
    {kind: "skill_file", skill: result[:skill], folder: folder, content_item: item,
     file_path: item.path.delete_prefix("#{folder.path}/")}
  end

  # Handing over the BYTES of a binary support file in a skill, and nothing else.
  #
  # A skill's support files keep the skill's surface on purpose: a PNG in a skill
  # is read, renamed and replaced through SkillFilesController, which offers a
  # drop zone over its bytes rather than an editor. That surface has no way to
  # serve the bytes, which the viewer needs for every image, PDF, audio file
  # and video in a skill.
  #
  # Only mode=download crosses over, and only for an attachment-kind row, which
  # is the one question AttachmentsController answers better: it holds the blob.
  # Show, edit and update stay with SkillFilesController, so the drop zone and
  # the rename-without-a-new-object path are its. ContentLinkResolver still
  # calls every file in a skill "skill_file", because that is what a *link* to
  # one means, and the link surfaces depend on it.
  def attachment_behind_skill_file(result, action)
    return result unless action == :download
    return result unless result && result[:kind] == "skill_file"
    return result unless result[:content_item]&.kind == "attachment"

    {kind: "attachment", content_item: result[:content_item], file_path: nil}
  end

  def skill_directory_at(path)
    folder = Folder.active.where(library_id: current_library.id).find_by("lower(path) = ?", path.to_s.downcase)
    skill = folder&.enclosing_skill
    skill && {kind: "skill_directory", folder: folder, skill: skill}
  end

  def making_a_file_in_a_skill?(result)
    result[:kind] == "skill" && SKILL_FILE_MODES.include?(params[:mode])
  end

  # Which controller draws or changes which resolved kind. A file inside a
  # skill is an ordinary content item at its own path, but it wears the skill's
  # chrome — the resolver is what tells the two apart. Written out rather than
  # constantized so a path cannot name a class this dispatch was never allowed
  # to reach. nil for anything else, an ordinary folder included.
  def controller_for_node(kind)
    case kind
    when "note" then NotesController
    when "prompt" then PromptsController
    when "attachment" then AttachmentsController
    when "skill" then SkillsController
    when "skill_file", "skill_directory" then SkillFilesController
    when "folder" then FoldersController
    end
  end

  # The kinds a person can ask the root for, which is a shorter list: the two
  # halves of a resolved skill are things the library holds, not things a query
  # parameter may name. A folder is absent on purpose too — it is not a kind of
  # content item, and its own routes key by id.
  def controller_for_kind(kind)
    case kind
    when "note" then NotesController
    when "prompt" then PromptsController
    when "attachment" then AttachmentsController
    when "skill" then SkillsController
    end
  end

  # The per-kind actions already address content by path — they just read it
  # out of the glob Rails named :slug.
  def glob_params_for(result)
    case result[:kind]
    when "skill", "folder"
      {slug: result[:folder].path}
    when "skill_file"
      {slug: result[:folder].path, file_path: result[:file_path]}
    when "skill_directory"
      skill = result[:skill]
      {slug: skill.path, dir_path: result[:folder].path.delete_prefix("#{skill.path}/")}
    else
      {slug: result[:content_item].path}
    end
  end

  # A kind answers only what its own controller implements. That is what keeps
  # the tables above from promising an attachment an editor,
  # without any kind carrying a second list of who can do what.
  def dispatchable?(controller_class, action)
    controller_class&.action_methods&.include?(action.to_s)
  end

  # Hand the request over. Assigning path_parameters clears the memoized params
  # hash, so the receiving controller sees the keys it expects; the shared
  # response object is what it renders into, and copying its body back marks
  # this action performed so Rails does not then look for a template of our own.
  # This route's own controller and action stay in place, because they are what
  # the page regenerates its own URL from.
  def dispatch_to(controller_class, action, extra_params = {})
    request.path_parameters = request.path_parameters.merge(extra_params)

    controller_class.dispatch(action, request, response)
    self.response_body = response.body
  end

  ActiveSupport.run_load_hooks(:library_controller, self)
end
