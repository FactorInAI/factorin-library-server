# frozen_string_literal: true

require "test_helper"

class FilePreviewHelperTest < ActionView::TestCase
  test "returns ruby for .rb files" do
    assert_equal "ruby", codemirror_language("app.rb")
  end

  test "returns javascript for .js files" do
    assert_equal "javascript", codemirror_language("app.js")
  end

  test "returns typescript for .ts files" do
    assert_equal "typescript", codemirror_language("app.ts")
  end

  test "returns python for .py files" do
    assert_equal "python", codemirror_language("script.py")
  end

  test "returns html for .html files" do
    assert_equal "html", codemirror_language("index.html")
  end

  test "returns css for .css files" do
    assert_equal "css", codemirror_language("styles.css")
  end

  test "returns yaml for .yml files" do
    assert_equal "yaml", codemirror_language("config.yml")
  end

  test "returns json for .json files" do
    assert_equal "json", codemirror_language("package.json")
  end

  test "returns go for .go files" do
    assert_equal "go", codemirror_language("main.go")
  end

  test "returns rust for .rs files" do
    assert_equal "rust", codemirror_language("main.rs")
  end

  test "returns markdown for .md files" do
    assert_equal "markdown", codemirror_language("README.md")
  end

  test "returns bash for .sh files" do
    assert_equal "bash", codemirror_language("script.sh")
  end

  test "returns docker for Dockerfile" do
    assert_equal "docker", codemirror_language("Dockerfile")
  end

  test "returns empty string for unknown extensions" do
    assert_equal "", codemirror_language("file.xyz")
  end

  test "returns empty string for files without extension" do
    assert_equal "", codemirror_language("LICENSE")
  end

  test "handles uppercase extensions" do
    assert_equal "ruby", codemirror_language("app.RB")
  end
end
