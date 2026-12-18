# frozen_string_literal: true

module FileBrowser
  # The clipboard text a library tree row can hand you: a markdown link and a
  # wikilink for anything in the library, a bare path for anything that has
  # one. Same shape as NodePaths: one class per family, picked by the
  # library's resolver (LibraryNodeResolver) and built from the node hash
  # (file_browser/README.md), so the row asks one object what it links as and
  # never branches on its kind to find out.
  #
  # Every class answers `link_items` and `path_items`. A family that has no
  # link form or no path form (a folder has no link form, the library root
  # neither) answers an empty array, which is what the menu builder already
  # treats as "offer nothing".
  module NodeLinks
    # Both forms empty. The library root gets this: it is not a thing a link
    # or a path names.
    class Base
      attr_reader :node, :label

      def initialize(node, label:)
        @node = node
        @label = label
      end

      # Markdown link / wikilink "copy to clipboard" menu items, or [] when
      # the node has no library path.
      #
      # Formats follow standard Obsidian syntax (markdown links are inline
      # `[text](target)`; wikilinks are `[[target|alias]]` with the target
      # first). Paths are rooted at the library folder — they exclude the
      # library slug, because the mounted root (the vault root, in Obsidian's
      # own word for a library) is the implicit prefix there.
      def link_items
        path = library_path
        return [] if path.blank?

        encoded = path.split("/").map { |segment| CGI.escapeURIComponent(segment) }.join("/")
        [
          {label: I18n.t("factorin_library.file_browser.menu.copy_markdown_link"), method: "clipboard", clipboard_text: "[#{title}](#{encoded})"},
          {label: I18n.t("factorin_library.file_browser.menu.copy_wikilink"), method: "clipboard", clipboard_text: "[[#{encoded}|#{title}]]"}
        ]
      end

      # The "Copy path" menu item, or [] when the node has no path of its own.
      def path_items
        path = copy_path
        return [] if path.blank?

        [{label: I18n.t("factorin_library.file_browser.menu.copy_path"), method: "clipboard", clipboard_text: path}]
      end

      private

      # Full library path from the library root, without the library slug;
      # nil when nothing in the library answers to this node.
      def library_path = nil

      # The path relative to the skill or tree root; nil when the node is
      # addressed some other way.
      def copy_path = nil

      # Link text: the leaf basename without a trailing .md, so the pasted
      # link reads like a note name.
      def title = label.to_s.sub(/\.md\z/i, "")

      def kind = node.dig(:ref, :kind)

      def skill_path = node.dig(:ref, :skill_path)

      def full_path = node[:full_path] || node[:name]
    end

    # note, prompt, attachment: the index row carries the path precomputed —
    # its folder's path plus its name — and copies as that same path.
    class ContentItemNodeLinks < Base
      private

      def library_path = node[:object]&.path

      def copy_path = library_path
    end

    # An ordinary folder copies its path. It has no link form: a link in a
    # note names a file or a skill (ContentLinkResolver), and one to a folder
    # would resolve to nothing.
    class FolderNodeLinks < Base
      private

      def copy_path = node.dig(:ref, :path)
    end

    # The skill folder links as its manifest, since SKILL.md is what makes a
    # folder a skill, and copies as the folder's own path.
    class SkillNodeLinks < Base
      private

      def library_path
        skill_path.present? ? "#{skill_path}/SKILL.md" : nil
      end

      def copy_path = skill_path
    end

    # A file or directory inside a skill. Both copy their path within the
    # skill; only a file has a library path to link to.
    class SkillFileNodeLinks < Base
      private

      def library_path
        return nil unless kind == "skill_file"
        return nil unless skill_path.present? && node[:full_path].present?

        "#{skill_path}/#{node[:full_path]}"
      end

      def copy_path = full_path
    end
  end
end
