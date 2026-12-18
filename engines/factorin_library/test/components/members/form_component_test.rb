# frozen_string_literal: true

require "test_helper"

# One member's form (Members::FormComponent): the role, offered Custom only
# where the form draws folders or the member already holds it, shown and not
# changed where the host locks it.
class Members::FormComponentTest < ViewComponent::TestCase
  setup do
    @admin = create_user!("admin")
    @library = create_library!(name: "Forms", owner: @admin)
    @membership = add_member!(@library, create_user!("member"), role: "editor")
  end

  def render_form(membership: @membership, locked: false)
    render_inline Members::FormComponent.new(membership: membership,
      grant_editor: LibraryGrantEditor.new(membership: membership), locked: locked)
  end

  test "the role select starts at the member's role" do
    render_form

    assert_selector "select[name='membership[role]'] option[selected][value='editor']"
  end

  test "a locked role is shown and not changed" do
    render_form(locked: true)

    assert_selector "select[name='membership[role]'][disabled]"
  end

  test "custom is offered with the folders" do
    render_inline Members::FormComponent.new(membership: @membership, grant_editor: LibraryGrantEditor.new(membership: @membership))

    assert_selector "[data-folder-grants] input[name='membership[grants_drawn]']", visible: :all
    assert_selector "select[name='membership[role]'] option[value='custom']"
  end
end
