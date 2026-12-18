# frozen_string_literal: true

# Keeps every open library tree current (FileBrowser::LibraryTreeComponent):
# what the shared write paths announce (LibraryChanges) is redrawn on the
# library's stream, which every tree drawn whole listens to. The engine
# subscribes it to those events itself (FactorinLibrary::Engine), so a host
# draws a live tree by drawing the tree.
#
#   broadcast_tree_refresh  the tree's shape changed: every tree reloads its
#                           frame, so each viewer gets the tree they may see
#   broadcast_node_replace  one file changed in place: its row is drawn again
#   broadcast_node_remove   one file left the tree: its row goes
#
# A replaced row is built the way the tree builds it
# (LibraryFolderTreeBuilder#file_node_for), with whatever a host adds to a
# row, and a file's row says nothing about who is looking: what the viewer
# may do to it is said by the folder it sits in, in their own tree
# (FileBrowser::NodeComponent#file_refusals). So one drawing of the row goes
# to every tree, whatever the role and the grants behind it.
#
# A broadcast failure never reaches the caller: the write it follows is
# already saved, so it is logged and dropped.
class LibraryTreeBroadcaster
  class << self
    # The stream every tree drawn whole listens to
    # (FileBrowser::LibraryTreeComponent#live_stream).
    def stream_for(library) = [library, "file_browser"]

    def broadcast_node_replace(content_item:)
      library = content_item.library
      node = LibraryFolderTreeBuilder.new(library: library).file_node_for(content_item)
      unless node
        # Gone from the index (archived), so gone from the tree. A file
        # inside a skill is drawn as the skill's, and has no row to touch.
        broadcast_node_remove(content_item: content_item) unless content_item.folder&.in_skill?
        return
      end

      tree = FileBrowser::LibraryTreeComponent.new(library: library, link_target_frame: "main_content")

      html = FactorinLibrary::ApplicationController.render(
        FileBrowser::NodeComponent.new(
          node: tree.decorate(node),
          resolver: tree.resolver,
          draggable: tree.draggable,
          context_menu_enabled: tree.context_menu_enabled,
          link_target_frame: tree.link_target_frame
        ),
        layout: false
      )
      Turbo::StreamsChannel.broadcast_replace_to(stream_for(library),
        target: FileBrowser::NodeComponent.dom_id_for(content_item), html: html)
    rescue => e
      Rails.logger.error("[LibraryTreeBroadcaster.broadcast_node_replace] content_item_id=#{content_item&.id} #{e.class}: #{e.message}")
    end

    def broadcast_node_remove(content_item:)
      library = content_item.library
      Turbo::StreamsChannel.broadcast_remove_to(stream_for(library),
        target: FileBrowser::NodeComponent.dom_id_for(content_item))
    rescue => e
      Rails.logger.error("[LibraryTreeBroadcaster.broadcast_node_remove] content_item_id=#{content_item&.id} #{e.class}: #{e.message}")
    end

    def broadcast_tree_refresh(library:)
      return unless library

      Turbo::StreamsChannel.broadcast_action_to(stream_for(library), action: "reload_frame", target: "file_browser_nav")
    rescue => e
      Rails.logger.error("[LibraryTreeBroadcaster.broadcast_tree_refresh] library_id=#{library&.id} #{e.class}: #{e.message}")
    end
  end
end
