# frozen_string_literal: true

module FactorinLibrary
  # The library core's Rails engine. Deliberately not isolated: its classes
  # keep their top-level names (Library, ContentItem, NoteManager) and their
  # tables, as a host's own classes would. Rails adds the engine's
  # app/models, app/models/concerns, app/domain, app/services, app/schemas,
  # app/jobs, app/controllers, app/components and app/helpers to each host's
  # autoload and eager-load paths, and reloads them in development like the
  # host's own.
  #
  # A host supplies ApplicationRecord and ApplicationJob, a User, the
  # controller the engine's pages inherit from (config.parent_controller),
  # and its additions through the load hooks the models, controllers and
  # components run (library-server/ARCHITECTURE.md is the host contract).
  class Engine < ::Rails::Engine
    # factorin_library_routes, which a host calls in its own routes to draw
    # the library's (FactorinLibrary::Routes). Ahead of the routes, which
    # Rails draws once the application has initialized.
    initializer "factorin_library.routes" do
      ActionDispatch::Routing::Mapper.include(FactorinLibrary::Routes)
    end

    # The engine's import map (config/importmap.rb), drawn into each host's
    # ahead of the host's own file, so a host's pin of the same name is the
    # one it gets. In development its scripts are watched like the host's.
    initializer "factorin_library.importmap", before: "importmap" do |app|
      app.config.importmap.paths << root.join("config/importmap.rb")
      app.config.importmap.cache_sweepers << root.join("app/javascript")
      app.config.importmap.cache_sweepers << root.join("vendor/javascript")
    end

    # Every open library tree redraws what the shared write paths announce
    # (LibraryChanges), whichever host serves it. Each block looks the
    # broadcaster up when the event comes, so a reload is picked up and
    # nothing is subscribed twice.
    initializer "factorin_library.tree_broadcasts" do
      ActiveSupport::Notifications.subscribe("library.tree_changed") do |event|
        LibraryTreeBroadcaster.broadcast_tree_refresh(library: event.payload[:library])
      end
      ActiveSupport::Notifications.subscribe("library.item_changed") do |event|
        LibraryTreeBroadcaster.broadcast_node_replace(content_item: event.payload[:content_item])
      end
      ActiveSupport::Notifications.subscribe("library.item_removed") do |event|
        LibraryTreeBroadcaster.broadcast_node_remove(content_item: event.payload[:content_item])
      end
    end

    # And every open activity feed loads its newest page again, whatever the
    # change was.
    initializer "factorin_library.activity_broadcasts" do
      %w[library.tree_changed library.item_changed library.item_removed].each do |name|
        ActiveSupport::Notifications.subscribe(name) do |event|
          library = event.payload[:library] || event.payload[:content_item]&.library
          LibraryActivityBroadcaster.broadcast_refresh(library: library)
        end
      end
    end

    # Its public files (public/: the icons and the web app manifest), served
    # to anyone, signed in or not, by every host: a deployment of the library
    # is identified by them. Served ahead of the routes, so neither a
    # library's glob nor sign-in ever sees these paths, and after the host's
    # own public files, so a host that keeps a file of the same name serves
    # its own.
    initializer "factorin_library.public_files" do |app|
      app.middleware.use ActionDispatch::Static, root.join("public").to_s,
        headers: app.config.public_file_server.headers || {}
    end

    # Its scripts and the packages it vendors, served by the host's asset
    # pipeline. Its app/assets directories (the mark, the fonts, the
    # stylesheet's sources) the pipeline adds for every engine on its own.
    initializer "factorin_library.assets" do |app|
      if app.config.respond_to?(:assets)
        app.config.assets.paths << root.join("app/javascript")
        app.config.assets.paths << root.join("vendor/javascript")
      end
    end
  end
end
