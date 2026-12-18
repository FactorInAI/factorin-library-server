# frozen_string_literal: true

module FileBrowser
  # Where a row of the library's tree takes its paths, its links and its
  # menu: the one place a library row's kind is read. FileBrowser::
  # NodeComponent asks the resolver its tree hands it and never its own kind,
  # so a host's tree of another kind of row (files somewhere else entirely)
  # draws the same row with a resolver of its own, answering the same three
  # methods.
  #
  #   resolver.paths_for(node)                  → a NodePaths object
  #   resolver.links_for(node, label:)          → a NodeLinks object
  #   resolver.menu_for(node, paths:, links:, …) → a NodeMenu object
  class LibraryNodeResolver
    # `navigate_frame` is the frame a delete or a new file navigates
    # afterwards, when the tree is drawn inside one.
    def initialize(navigate_frame: nil)
      @navigate_frame = navigate_frame
    end

    attr_reader :navigate_frame

    def paths_for(node)
      klass = case kind(node)
      when "folder" then NodePaths::FolderNodePaths
      when *ContentItem::KINDS then NodePaths::ContentItemNodePaths
      when "skill" then NodePaths::SkillNodePaths
      when "skill_file", "skill_folder" then NodePaths::SkillFileNodePaths
      else NodePaths::Base
      end
      klass.new(node, navigate_frame: navigate_frame)
    end

    def links_for(node, label:)
      klass = case kind(node)
      when "folder" then NodeLinks::FolderNodeLinks
      when *ContentItem::KINDS then NodeLinks::ContentItemNodeLinks
      when "skill" then NodeLinks::SkillNodeLinks
      when "skill_file", "skill_folder" then NodeLinks::SkillFileNodeLinks
      else NodeLinks::Base
      end
      klass.new(node, label: label)
    end

    def menu_for(node, **options)
      folder = node[:type] == :folder
      klass = case [kind(node), node.dig(:ref, :subscope)]
      in ["skill", _] if folder then NodeMenu::SkillMenu
      in [_, "skill"] if folder then NodeMenu::SkillFolderMenu
      in ["skill_file", _] then NodeMenu::SkillFileMenu
      else folder ? NodeMenu::FolderMenu : NodeMenu::ContentFileMenu
      end
      klass.new(node, **options)
    end

    private

    def kind(node) = node.dig(:ref, :kind)
  end
end
