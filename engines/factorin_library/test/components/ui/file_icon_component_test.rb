# frozen_string_literal: true

require "test_helper"

module Ui
  class FileIconComponentTest < ViewComponent::TestCase
    test "renders code icon for Ruby file" do
      render_inline Ui::FileIconComponent.new(filename: "app.rb")

      assert_selector "svg[data-icon='code'].text-red-600"
    end

    test "renders code icon for JavaScript file" do
      render_inline Ui::FileIconComponent.new(filename: "app.js")

      assert_selector "svg[data-icon='code'].text-yellow-500"
    end

    test "renders code icon for Python file" do
      render_inline Ui::FileIconComponent.new(filename: "script.py")

      assert_selector "svg[data-icon='code'].text-blue-500"
    end

    test "renders image icon for PNG file" do
      render_inline Ui::FileIconComponent.new(filename: "logo.png")

      assert_selector "svg[data-icon='image'].text-green-500"
    end

    # Gray, not blue. Blue is a note's color, and this icon is what a markdown
    # file gets when it is *not* one — a skill's support file, an
    # attachment. Coloring both blue would make them look like one
    # thing.
    test "renders a gray doc for a Markdown file that is not a note" do
      render_inline Ui::FileIconComponent.new(filename: "README.md")

      assert_selector "svg[data-icon='file']"
      assert_no_selector "i.text-blue-600"
    end

    test "renders table icon for CSV file" do
      render_inline Ui::FileIconComponent.new(filename: "data.csv")

      assert_selector "svg[data-icon='table'].text-green-600"
    end

    test "renders notebook icon for Jupyter notebook" do
      render_inline Ui::FileIconComponent.new(filename: "analysis.ipynb")

      assert_selector "svg[data-icon='file-code'].text-orange-600"
    end

    # A hue here means "this is a Ruby file", which is the one thing the semantic
    # tokens cannot say. Having no mapping is not a category, so the fallback is
    # a token — and being a token it mirrors on its own, with no `dark:` half.
    test "an unmapped extension falls to the token, not to a hue" do
      render_inline Ui::FileIconComponent.new(filename: "file.xyz")

      assert_selector "svg[data-icon='file'].text-disabled-foreground"
      assert_no_selector "i[class*='dark:text-']"
    end

    test "a file with no extension at all falls the same way" do
      render_inline Ui::FileIconComponent.new(filename: "Makefile")

      assert_selector "svg[data-icon='file'].text-disabled-foreground"
    end

    test "takes the icon size of the text it sits in" do
      render_inline Ui::FileIconComponent.new(filename: "app.rb")

      assert_selector "svg.size-\\(--icon-size\\)"
      assert_no_selector "svg[class*='text-body']"
    end

    test "color mapping for various file types" do
      {
        "app.rb" => "text-red-600",
        "app.js" => "text-yellow-500",
        "app.ts" => "text-blue-600",
        "script.py" => "text-blue-500",
        "main.go" => "text-cyan-600",
        "main.rs" => "text-orange-600",
        "config.yml" => "text-red-500",
        "data.json" => "text-yellow-600"
      }.each do |filename, color_class|
        render_inline Ui::FileIconComponent.new(filename: filename)
        assert_selector "svg.#{color_class}"
      end
    end
  end
end
