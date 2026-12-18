# frozen_string_literal: true

require "test_helper"

# The menu beside the library's name (Layout::LibrarySwitcherComponent): the
# other libraries the person reaches, each switched to through the engine's
# switch, and nothing at all for somebody with no other library unless a host
# has a link to put below them. What a host adds there is its own test's.
class Layout::LibrarySwitcherComponentTest < ViewComponent::TestCase
  setup do
    @person = create_user!("person")
    @library = create_library!(name: "Home shelf", owner: @person)
  end

  test "lists the other libraries the person reaches, each a switch to it" do
    other = create_library!(name: "Second shelf", owner: create_user!("owner"))
    add_member!(other, @person, role: "viewer")
    granted = create_library!(name: "Granted shelf", owner: create_user!("owner"))
    grant!(@person, create_folder!(library: granted, name: "Shared"))

    render_inline Layout::LibrarySwitcherComponent.new(library: @library, user: @person)

    assert_selector "[data-library-switcher]"
    assert_selector "form[action^='#{library_switch_path(other.slug)}'] [data-library-switch='#{other.slug}']", text: "Second shelf"
    assert_selector "[data-library-switch='#{granted.slug}']"
    assert_no_selector "[data-library-switch='#{@library.slug}']"
  end

  test "draws nothing for somebody with no other library" do
    render_inline without_host_footer(Layout::LibrarySwitcherComponent.new(library: @library, user: @person))

    assert_no_selector "[data-library-switcher]"
  end

  test "draws a host's footer link for somebody with no other library, and no list" do
    component = without_host_footer(Layout::LibrarySwitcherComponent.new(library: @library, user: @person))
    component.with_footer_link { "<a href='/somewhere'>Somewhere</a>".html_safe }

    render_inline component

    assert_selector "[data-library-switcher] a[href='/somewhere']", text: "Somewhere"
    assert_no_selector "[data-library-switcher] ul"
    assert_no_selector "[data-library-switcher] .border-t"
  end

  # The component as the engine draws it, without the footer the host running
  # this test fills in before it renders.
  def without_host_footer(component)
    component.define_singleton_method(:before_render) {}
    component
  end

  def library_switch_path(slug) = Rails.application.routes.url_helpers.library_switch_path(slug)
end
