# frozen_string_literal: true

require "test_helper"

# The shell owns the page's scrolling, so no page arranges its own: one that
# forgot would simply be clipped beside the file browser.
class FileBrowser::ShellComponentTest < ViewComponent::TestCase
  setup do
    @library = create_library!(name: "Shell Orchard", owner: create_user!("owner"))
  end

  def routes = Rails.application.routes.url_helpers

  test "the page frame is the scroll container" do
    render_inline(FileBrowser::ShellComponent.new(library: @library, frame_id: "main_content")) do |shell|
      shell.with_page { "page body" }
    end

    assert_selector "turbo-frame#main_content.overflow-y-auto", text: "page body"
  end

  # The tree is a lazy frame of its own, so a page is never held up by it.
  test "the sidebar loads the library's tree lazily" do
    render_inline(FileBrowser::ShellComponent.new(library: @library))

    assert_selector "turbo-frame#file_browser_nav[src='#{routes.library_sidebar_nav_path(@library.slug)}']"
  end

  # Drawn once: the drawer borrows the body rather than drawing a second tree
  # with the same ids and a second subscription.
  test "the sidebar's body is drawn once" do
    render_inline(FileBrowser::ShellComponent.new(library: @library))

    assert_selector "turbo-frame#file_browser_nav", count: 1
    assert_selector "[data-controller~='sidebar-nav']", count: 1
  end

  # The library's tree takes files and folders dropped from the desktop, and
  # sends them to the folder upload; a host's own tree does not.
  test "the library's tree takes a drop from the desktop, and a host's tree does not" do
    render_inline(FileBrowser::ShellComponent.new(library: @library))
    assert_selector "[data-controller~='tree-upload'][data-tree-upload-url-value='#{routes.library_upload_folder_path(@library.slug)}']"
    assert_selector "[data-tree-upload-target='status'][hidden]", visible: :all

    render_inline(FileBrowser::ShellComponent.new(library: @library)) { |shell| shell.with_tree { "host tree" } }
    assert_no_selector "[data-controller~='tree-upload']"
  end

  test "a host's own tree takes the library's place" do
    render_inline(FileBrowser::ShellComponent.new(library: @library)) do |shell|
      shell.with_tree { "host tree" }
    end

    assert_text "host tree"
    assert_no_selector "turbo-frame#file_browser_nav"
  end

  test "with nothing picked the pane shows the placeholder" do
    render_inline(FileBrowser::ShellComponent.new(library: @library)) do |shell|
      shell.with_placeholder { "pick a file" }
    end

    assert_selector "turbo-frame#main_content", text: "pick a file"
  end

  test "a shell that cannot close is no drawer" do
    render_inline(FileBrowser::ShellComponent.new(library: @library, closeable: false))

    assert_no_selector "[data-controller~='sidebar-toggle']"
    assert_no_selector "dialog[data-sidebar-toggle-target='drawer']"
    assert_no_selector "button[aria-label='Open sidebar']"
  end

  test "a closeable shell starts collapsed when its host says so" do
    render_inline(FileBrowser::ShellComponent.new(library: @library, closed: true))

    assert_selector "[data-controller~='sidebar-toggle']"
    assert_selector "aside.collapsed[data-sidebar-toggle-target='sidebar']"
  end
end
