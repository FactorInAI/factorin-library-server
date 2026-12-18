# frozen_string_literal: true

require "test_helper"

# The list's rows are data, and the badges on a row are its caller's: the list
# draws Read-only from `read_only:` and whatever `badges:` holds, in order,
# and knows nothing of what they mean.
class Ui::ResourceListComponentTest < ViewComponent::TestCase
  def row(**overrides)
    {title: "Recipes", path: "/library/recipes", updated_at: 2.days.ago}.merge(overrides)
  end

  test "a row is a link with its title and when it was last edited" do
    render_inline Ui::ResourceListComponent.new(items: [row])

    assert_selector "a[href='/library/recipes']", text: /Recipes/
    assert_text "Updated 2 days ago"
  end

  test "a row draws each of its badges after the title, in order" do
    badges = [
      Ui::StatusBadgeComponent.new(tone: :success, label: "Chosen", size: :xs),
      Ui::KindBadgeComponent.new(label: "Skill")
    ]
    render_inline Ui::ResourceListComponent.new(items: [row(badges: badges)])

    assert_selector "a span.bg-success-container", text: "Chosen"
    assert_selector "a span.bg-info-container", text: "Skill"
    assert_operator page.text.index("Recipes"), :<, page.text.index("Chosen")
    assert_operator page.text.index("Chosen"), :<, page.text.index("Skill")
  end

  test "read-only is the list's own badge, before the caller's" do
    badges = [Ui::StatusBadgeComponent.new(tone: :success, label: "Chosen", size: :xs)]
    render_inline Ui::ResourceListComponent.new(items: [row(read_only: true, badges: badges)])

    assert_selector "a span.bg-muted", text: "Read-only"
    assert_operator page.text.index("Read-only"), :<, page.text.index("Chosen")
  end

  test "a row with no badges draws none" do
    render_inline Ui::ResourceListComponent.new(items: [row, row(title: "Notes", badges: nil)])

    assert_selector "a", count: 2
    assert_no_selector "a span.rounded-full"
  end

  test "an empty list says so in one quiet sentence" do
    render_inline Ui::ResourceListComponent.new(items: [], empty_message: "No notes yet.")

    assert_selector "p.italic", text: "No notes yet."
  end
end
