# frozen_string_literal: true

require "test_helper"

module FileBrowser
  # The sidebar draws every folder in the library and renders on every page, so
  # anything it asks per folder is a cost that grows with the library — which is
  # exactly the library somebody brings with them. This pins the shape: building
  # the tree costs the same number of queries whether the library holds two
  # folders or twenty.
  class QueryCountTest < ViewComponent::TestCase
    setup do
      @owner = create_user!("owner")
      @library = create_library!(name: "Counted Orchard", owner: @owner)
      create_folder!(library: @library, name: "tasks")
      create_note!(library: @library, name: "Plan.md")
      create_skill!(library: @library, name: "github-search")
    end

    def browser(library = @library)
      LibraryTreeComponent.new(library: library, context_menu_enabled: true)
    end

    def build_tree
      browser.decorated_tree
    end

    # The per-node context menu is built while the node renders, not while the
    # tree is decorated, so the cost this test is about only shows up here.
    def render_tree(library = @library)
      render_inline(browser(library))
    end

    # Real queries only — schema lookups and transaction bookkeeping are noise.
    def count_queries
      count = 0
      subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
        next if payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached]
        count += 1
      end
      yield
      count
    ensure
      ActiveSupport::Notifications.unsubscribe(subscriber)
    end

    test "building the tree costs the same whether the library holds two folders or twenty" do
      # A fresh record for each render, loaded outside the count, so neither
      # inherits what the other loaded through it.
      before = Library.find(@library.id)
      baseline = count_queries { render_tree(before) }

      18.times { |i| create_folder!(library: @library, name: "folder-#{i}") }

      after = Library.find(@library.id)
      assert_equal baseline, count_queries { render_tree(after) },
        "the tree asks something per folder"
    end

    # Convert to skill hangs off SKILL.md, so the tree never asks whether a
    # folder could become one — and therefore issues no per-folder query.
    test "the tree asks nothing per folder" do
      create_folder!(library: @library, name: "plain-folder")

      assert_empty build_tree[:children]
        .filter_map { |node| node[:ref] }
        .select { |ref| ref.key?(:convertible_to_skill) },
        "the tree carries no convertibility flag; the dropdown decides from SKILL.md"
    end
  end
end
