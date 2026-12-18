# frozen_string_literal: true

require "test_helper"

# A glyph by name, inline, from the engine's own Phosphor set.
class Ui::IconComponentTest < ViewComponent::TestCase
  test "draws the named glyph inline and hidden from assistive technology" do
    render_inline(Ui::IconComponent.new(:check))

    assert_selector "svg[data-icon='check'][aria-hidden='true'] path"
    # Read from the markup: an HTML parser may lowercase the attribute's name.
    assert_includes rendered_content, %(viewBox="0 0 256 256")
    assert_selector "svg.size-\\(--icon-size\\)"
  end

  test "a name with underscores is the Phosphor name with hyphens" do
    render_inline(Ui::IconComponent.new(:check_circle))

    assert_selector "svg[data-icon='check-circle']"
  end

  test "a size in the caller's classes replaces the default" do
    render_inline(Ui::IconComponent.new(:x, class: "size-5 text-muted-foreground"))

    assert_selector "svg.size-5.text-muted-foreground"
    assert_no_selector "svg.size-\\(--icon-size\\)"
  end

  test "spins, and carries a label when it is the only content" do
    render_inline(Ui::IconComponent.new(:spinner, spin: true, label: "Loading"))

    assert_selector "svg.animate-spin[role='img'][aria-label='Loading']"
    assert_no_selector "svg[aria-hidden]"
  end

  test "the composites color their two parts through custom properties" do
    render_inline(Ui::IconComponent.new(:file_check, class: "[--icon-primary:var(--color-success)]"))

    assert_selector "svg[data-icon='file-check'] path.icon-primary"
    assert_selector "svg[data-icon='file-check'] path.icon-secondary"
  end

  test "an unknown name raises rather than drawing nothing" do
    assert_raises(Ui::IconComponent::UnknownIcon) do
      render_inline(Ui::IconComponent.new(:no_such_glyph))
    end
  end

  # The set is Phosphor's, under its MIT license, and nothing else.
  # One drawing per name, so a name always looks the same.
  test "every glyph it may draw is vendored once, and nothing else is, with the license" do
    root = Ui::IconComponent::ROOT
    lines = File.readlines(File.join(root, "GLYPHS"), chomp: true).reject { |line| line.strip.empty? || line.start_with?("#") }
    names = lines.map { |line| line.split.first }

    assert_operator names.size, :>, 0
    lines.each { |line| assert_includes [nil, "regular"], line.split[1], "GLYPHS: #{line}" }
    assert_equal names.sort, Dir[File.join(root, "svg", "*.svg")].map { File.basename(it, ".svg") }.sort
    assert_includes File.read(File.join(root, "LICENSE")), "Phosphor Icons"
  end
end
