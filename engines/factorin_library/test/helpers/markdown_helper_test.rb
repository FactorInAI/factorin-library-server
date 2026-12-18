# frozen_string_literal: true

require "test_helper"

class MarkdownHelperTest < ActionView::TestCase
  test "renders the GitHub extensions a note is written with" do
    html = render_markdown("| a | b |\n|---|---|\n| 1 | 2 |\n\nhttps://example.com\n- [ ] todo")

    assert_includes html, "<td>1</td>"
    assert_includes html, %(<a href="https://example.com">)
    assert_includes html, "todo"
  end

  test "keeps a single newline as a line break" do
    assert_match(/one<br\s*\/?>\s*two/, render_markdown("one\ntwo"))
  end

  test "drops an image" do
    assert_not_includes render_markdown("![x](https://example.com/x.png)"), "<img"
  end
end
