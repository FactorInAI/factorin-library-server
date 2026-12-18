# frozen_string_literal: true

module FileBrowser
  # The URLs a library tree row's actions post to, one small class per node
  # kind. The kind is read once, by the library's resolver
  # (LibraryNodeResolver), and each class knows only the routes its family
  # has; the row itself never asks what kind it is.
  #
  # Every class answers the same method names. A method a family has no
  # answer for returns nil, which is what the menu builder already treats as
  # "offer nothing". A tree of another kind (a host's) brings classes of its
  # own on this Base, through its own resolver.
  #
  # Built from the node hash (file_browser/README.md) rather than a view
  # context.
  module NodePaths
    # Every method, answered nil. The library root and any kind the tree grows
    # later get this and offer no actions until someone writes them a class.
    class Base
      attr_reader :node, :navigate_frame

      def initialize(node, navigate_frame: nil)
        @node = node
        @navigate_frame = navigate_frame
      end

      # Where a PATCH move posts; nil when the node cannot be dragged.
      def move_path = nil

      # DELETE for the node itself (archive for library rows).
      def delete_path = nil

      # Where to go after a delete. Every family answers nil when the node
      # lacks what its route needs: the menu builder reads this beside
      # delete_path, before it knows whether there is a delete at all.
      def delete_navigate_to = nil

      # GET for the "New File" form beside this node.
      def new_file_path = nil

      # DELETE for a directory node and everything in it.
      def directory_delete_path = nil

      # GET that hands over an attachment's bytes.
      def download_path = nil

      private

      def library_slug = node.dig(:ref, :library_slug)

      def kind = node.dig(:ref, :kind)

      def full_path = node[:full_path] || node[:name]

      # The directory a sibling "New File" form should default to: the node's
      # own directory, with a trailing slash, or `fallback` at the root.
      def directory_of(path, fallback: "")
        parts = path.to_s.split("/")
        (parts.size > 1) ? "#{parts[0..-2].join("/")}/" : fallback
      end

      def frame_opts
        navigate_frame.present? ? {navigate_frame: navigate_frame} : {}
      end

      def routes
        Rails.application.routes.url_helpers
      end
    end

    # A folder is the one row addressed by id: renaming one rewrites its path
    # and every descendant's, so no path is a stable handle.
    class FolderNodePaths < Base
      def move_path
        routes.library_move_folder_path(library_slug, id: folder_id) if folder_id && library_slug
      end

      def delete_path
        routes.library_folder_path(library_slug, id: folder_id) if folder_id && library_slug
      end

      def delete_navigate_to
        routes.library_root_path(library_slug: library_slug) if library_slug
      end

      private

      def folder_id = node.dig(:ref, :folder_id)
    end

    # note, prompt, attachment: addressed by library path through
    # LibraryPathBuilder, whose modes are the item's own page's verbs.
    class ContentItemNodePaths < Base
      def move_path
        return nil unless library_slug && library_path

        LibraryPathBuilder.page_path(library_path, library: library_slug, mode: :move)
      end

      def delete_path
        return nil unless library_path

        LibraryPathBuilder.page_path(library_path, library: library_slug)
      end

      def delete_navigate_to
        routes.library_root_path(library_slug: library_slug) if library_slug
      end

      # An attachment's link opens a download; nothing else has bytes to hand over.
      def download_path
        return nil unless kind == "attachment" && library_path && library_slug

        LibraryPathBuilder.page_path(library_path, library: library_slug, mode: :download)
      end

      private

      def library_path = node[:object]&.path
    end

    # The skill folder itself, addressed by its skill path.
    class SkillNodePaths < Base
      def move_path
        return nil unless library_slug && skill_path

        LibraryPathBuilder.page_path(skill_path, library: library_slug, mode: :move)
      end

      def delete_path
        return nil unless skill_path

        LibraryPathBuilder.page_path(skill_path, library: library_slug)
      end

      def delete_navigate_to
        routes.library_root_path(library_slug: library_slug) if library_slug
      end

      private

      def skill_path = node.dig(:ref, :skill_path)
    end

    # A file or directory inside a skill: the skill's path plus the node's
    # path within it.
    class SkillFileNodePaths < Base
      def new_file_path
        return nil unless kind == "skill_file" && skill_path && library_slug

        LibraryPathBuilder.page_path(skill_path, library: library_slug,
          mode: :new_file, directory: directory_of(full_path, fallback: "references/"))
      end

      def delete_path
        return nil unless kind == "skill_file" && skill_path && library_slug

        LibraryPathBuilder.page_path(File.join(skill_path, full_path), library: library_slug)
      end

      def directory_delete_path
        return nil unless kind == "skill_folder" && node.dig(:ref, :subscope) == "skill"
        return nil unless skill_path && library_slug

        LibraryPathBuilder.page_path(File.join(skill_path, full_path),
          library: library_slug, mode: :destroy_directory)
      end

      private

      def skill_path = node.dig(:ref, :skill_path)
    end
  end
end
