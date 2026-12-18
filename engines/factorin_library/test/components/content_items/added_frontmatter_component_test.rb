require "test_helper"

class ContentItems::AddedFrontmatterComponentTest < ViewComponent::TestCase
  test "an unsaved form has no facade or added frontmatter" do
    render_inline ContentItems::AddedFrontmatterComponent.new(facade: nil, readonly: true)
    assert_empty rendered_content
  end
end
