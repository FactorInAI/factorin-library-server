# frozen_string_literal: true

require "test_helper"

module FileBrowser
  # What a row of the library's tree copies to the clipboard, one family per
  # kind as the library's resolver picks it: the two link forms for anything
  # in the library, a bare path for anything addressed by path alone, and a
  # folder's path without a link form. Built from the node hash the README
  # documents, with no view context.
  class NodeLinksTest < ActiveSupport::TestCase
    def links_for(node, label: node[:name])
      LibraryNodeResolver.new.links_for(node, label: label)
    end

    def clipboard(items) = items.to_h { |item| [item[:label], item[:clipboard_text]] }

    test "a note links by its library path with the label as link text" do
      object = Struct.new(:path).new("Projects/Plan.md")
      links = links_for({name: "Plan.md", ref: {kind: "note"}, object: object}, label: "Plan")

      assert_equal(
        {"Copy markdown link" => "[Plan](Projects/Plan.md)", "Copy wikilink" => "[[Projects/Plan.md|Plan]]"},
        clipboard(links.link_items)
      )
      assert_equal({"Copy path" => "Projects/Plan.md"}, clipboard(links.path_items))
    end

    test "link paths are percent-encoded per segment and the label loses its .md" do
      object = Struct.new(:path).new("A B/C&D.md")
      links = links_for({name: "C&D.md", ref: {kind: "attachment"}, object: object}, label: "C&D.md")

      assert_equal "[C&D](A%20B/C%26D.md)", links.link_items.first[:clipboard_text]
    end

    test "a content item without an index row offers no link" do
      assert_empty links_for({name: "Plan.md", ref: {kind: "prompt"}}).link_items
    end

    test "a skill links as its SKILL.md and copies its own path" do
      links = links_for({name: "deploy", ref: {kind: "skill", skill_path: "Skills/deploy"}})

      assert_equal "[deploy](Skills/deploy/SKILL.md)", links.link_items.first[:clipboard_text]
      assert_equal "Skills/deploy", links.path_items.first[:clipboard_text]
    end

    test "a skill file links at the skill's path plus its own, and copies its path within the skill" do
      links = links_for({name: "api.md", full_path: "references/api.md",
                         ref: {kind: "skill_file", skill_path: "Skills/deploy"}})

      assert_equal "[[Skills/deploy/references/api.md|api]]", links.link_items.last[:clipboard_text]
      assert_equal "references/api.md", links.path_items.first[:clipboard_text]
    end

    test "a skill sub-folder copies its path but has no link form" do
      links = links_for({name: "references", full_path: "references",
                         ref: {kind: "skill_folder", skill_path: "Skills/deploy", subscope: "skill"}})

      assert_empty links.link_items
      assert_equal "references", links.path_items.first[:clipboard_text]
    end

    # A link in a note names a file or a skill; one to a folder resolves to
    # nothing, so a folder copies its path and no link.
    test "a folder copies its path, and has no link form" do
      links = links_for({name: "Plans", ref: {kind: "folder", path: "Projects/Plans"}})

      assert_empty links.link_items
      assert_equal({"Copy path" => "Projects/Plans"}, clipboard(links.path_items))
    end

    test "the library root offers nothing" do
      links = links_for({name: "x", ref: {kind: "library"}})

      assert_empty links.link_items
      assert_empty links.path_items
    end
  end
end
