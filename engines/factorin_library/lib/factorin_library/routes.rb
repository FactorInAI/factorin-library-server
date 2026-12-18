# frozen_string_literal: true

module FactorinLibrary
  # The library's routes, drawn by the host where it wants them:
  #
  #   Rails.application.routes.draw do
  #     factorin_library_routes(constraint: SignedIn.new) do |signed_in|
  #       # the host's own routes under /:library_slug, ahead of the glob
  #     end
  #   end
  #
  # A host calls this rather than the engine drawing its own routes because
  # order is the whole of it. The glob at the bottom claims every path under a
  # library's slug, so whatever else a host serves there has to be drawn
  # inside the same scope ahead of it, and an engine's own config/routes.rb
  # cannot be placed between the two.
  #
  # The scope is drawn twice when the host names a constraint for a signed-in
  # request: once inside it, with the route helpers' names, and once outside
  # it with none, so an anonymous visitor reaches the same actions and is sent
  # to sign in from there, landing back where they asked. The block is called
  # once for each, told which (`signed_in`), so a host draws its own routes'
  # names once. With no constraint there is one scope and the block is called
  # once, with true.
  #
  # Ahead of both, and once, it draws the pages about a library rather than
  # in it, under /libraries/:library_slug (its people, invitations, settings,
  # export and the switch to it), and the page an invitation's link opens,
  # /invitations/:token. Their first segments are the core's reserved slugs,
  # so no library's glob ever reads them, and each action asks for a session
  # itself.
  #
  # The engine is not namespace-isolated, so every helper name and URL is
  # the one the host would have drawn itself (`library_root_path`,
  # `library_item_path`, …).
  module Routes
    # A folder's id, as a route takes one: where a GET is addressed by a
    # folder's id, nothing that is not one is taken from the library's own
    # paths.
    FOLDER_ID = /\h{8}-\h{4}-\h{4}-\h{4}-\h{12}/

    def factorin_library_routes(constraint: nil, &host_routes)
      draw_factorin_library_people_routes
      if constraint
        constraints(constraint) { draw_factorin_library_scope(true, &host_routes) }
        draw_factorin_library_scope(false, &host_routes)
      else
        draw_factorin_library_scope(true, &host_routes)
      end
    end

    private

    # A library's people and settings (MembersController,
    # InvitationsController, LibrarySettingsController), switching to it
    # (LibrarySwitchesController), and an invitation's own page, where it is
    # accepted or declined. A member and an invitation are addressed by their
    # ids and tokens, which never change.
    def draw_factorin_library_people_routes
      # Named in full, as Rails names a resource's routes
      # (`edit_library_member_path`), rather than under a scope's prefix.
      scope "libraries/:library_slug", constraints: factorin_library_slug_constraint do
        get "members", to: "members#index", as: :library_members
        get "members/:id/edit", to: "members#edit", as: :edit_library_member
        patch "members/:id", to: "members#update", as: :library_member
        delete "members/:id", to: "members#destroy"

        get "invitations/new", to: "invitations#new", as: :new_library_invitation
        post "invitations", to: "invitations#create", as: :library_invitations
        get "invitations/:id/edit", to: "invitations#edit", as: :edit_library_invitation
        patch "invitations/:id", to: "invitations#update", as: :library_invitation
        delete "invitations/:id", to: "invitations#destroy"
        post "invitations/:id/resend", to: "invitations#resend", as: :resend_library_invitation

        get "settings", to: "library_settings#edit", as: :library_settings
        patch "settings", to: "library_settings#update"
        get "export", to: "library_settings#export", as: :library_export
        post "import", to: "library_settings#import", as: :library_import

        post "switch", to: "library_switches#create", as: :library_switch
      end

      scope "invitations/:token", controller: :invitations do
        get "", action: :show, as: :invitation
        delete "", action: :decline
        get "sign_in", action: :sign_in, as: :sign_in_invitation
        post "accept", action: :accept, as: :accept_invitation
      end
    end

    # A slug no library may take (Library.reserved_slugs) is never read as
    # one, so the host's own first segments are never a library's.
    def factorin_library_slug_constraint
      lambda do |request|
        slug = request.path_parameters[:library_slug]
        slug.present? && !Library.reserved_slugs.include?(slug.downcase)
      end
    end

    def draw_factorin_library_scope(signed_in, &host_routes)
      if signed_in
        scope ":library_slug", as: :library, constraints: factorin_library_slug_constraint do
          draw_factorin_library_routes
          host_routes&.call(true)
          draw_factorin_library_glob(named: true)
        end
      else
        scope ":library_slug", constraints: factorin_library_slug_constraint do
          # The tree, lazily, and the root. Their helper names are the
          # signed-in scope's.
          get "sidebar_nav", to: "file_browser#tree", as: nil
          get "", to: "library#index", as: nil
          host_routes&.call(false)
          draw_factorin_library_glob(named: false)
        end
      end
    end

    def draw_factorin_library_routes
      # The library root, and every verb it answers (LibraryController::
      # ROOT_MODES). With no kind it is the library's own page; with one it
      # is that kind's listing, ?mode=new is the form that makes one, and
      # POSTing here makes it. A kind is a filter and a thing you make, never
      # a place, and a verb is a mode and never a segment, so the only name
      # claimed at the top of a library is the library's own: a folder may be
      # called "notes", and it may be called "new".
      root to: "library#index"
      post "", to: "library#create", as: nil, format: false

      # The tree, loaded into the sidebar as a lazy frame so the page it sits
      # beside is not held up by it (FileBrowserController#tree).
      get "sidebar_nav", to: "file_browser#tree", as: :sidebar_nav

      # A folder is addressed by id, not by path: renaming one rewrites its own
      # path and every descendant's, so no path is a stable handle. Everything
      # else in the library is addressed by its path, through the glob at the
      # bottom of this scope.
      get "folders/new", to: "folders#new", as: :new_folder, format: false
      post "folders", to: "folders#create", as: :folders, format: false
      # A directory from the desktop, its shape kept. Paths travel beside their
      # files (files[i][path] + files[i][file]) because Rack keeps a filename's
      # basename only; the client batches under Rack's part limit.
      post "folders/upload", to: "folders#upload", as: :upload_folder, format: false
      patch "folders/:id/move", to: "folders#move", as: :move_folder, format: false
      patch "folders/:id/convert", to: "folders#convert", as: :convert_folder, format: false
      # Bring a mirror, or the mirror the folder sits in, to its ref.
      patch "folders/:id/git_sync", to: "folders#git_sync", as: :git_sync_folder, format: false
      # A folder put back the way it was at a point in time: the page that
      # says what a restore to the chosen time would do, and the restore a
      # person confirms from it.
      #
      # The page is a GET, as the library's own pages are, and a library may
      # keep a folder at folders/Plans/restore: only an id is taken for one
      # here, and any other path falls through to the glob below.
      get "folders/:id/restore", to: "folders#restore", as: :restore_folder, format: false,
        constraints: {id: FOLDER_ID}
      post "folders/:id/restore", to: "folders#apply_restore", format: false
      get "folders/:id/restore/diff", to: "folders#restore_diff", as: :restore_folder_diff, format: false,
        constraints: {id: FOLDER_ID}
      # Only the verbs that need a stable handle key by id; a folder's page
      # posts to its library path like every other page.
      delete "folders/:id", to: "folders#destroy", as: :folder, format: false

      # A version of an item: rolled back to (a new version with its
      # payload, so history only grows) and compared with the one before.
      post "content_items/:content_item_id/versions/:version_number/rollback",
        to: "content_item_versions#rollback",
        as: :rollback_content_item_version
      get "content_items/:content_item_id/versions/:version_number/diff",
        to: "content_item_versions#diff",
        as: :diff_content_item_version
    end

    # The library glob, and it goes last. One URL per node in the library:
    # the library slug followed by the node's own path, folders plus name, no
    # kind in front of it. The names claimed above it are the ones that are
    # not paths at all, and this catches everything else, so a link between
    # two library files resolves in the browser exactly as it does through
    # the resolver.
    #
    # No verb ever appears as a path segment (LibraryController::MODES), so a
    # folder may be named "edit" without the router having to guess.
    # `format: false` keeps "notes/a.md" a name and not a .md format request.
    #
    # Every method, not just GET: reading a node, editing it, moving it,
    # converting it and deleting it are all things done to the thing at this
    # address, and none of them is a different address.
    def draw_factorin_library_glob(named:)
      get "*path", to: "library#show", as: (named ? :item : nil), format: false
      match "*path", to: "library#act", via: [:post, :patch, :put, :delete], format: false,
        **(named ? {} : {as: nil})
    end
  end
end
