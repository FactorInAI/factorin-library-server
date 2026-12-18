# frozen_string_literal: true

require "test_helper"

module Files
  # Covers relative-link resolution in rendered markdown. Skills are
  # self-contained trees, so relative links
  # must resolve internally against the current file's path. See
  # Files::ViewerComponent#render_markdown_with_links.
  #
  # A markdown *file* is not rendered to HTML — it is source-only, like every
  # other text file (FilePreviewHelper::VIEW_ONLY_TYPES) — so these exercise
  # the rewriter directly. It is on screen all the same: a notebook's markdown
  # cells go through it. In source view the same links stay live by a different
  # route, as click handlers on CodeMirror's link nodes rather than anchors
  # (codemirror_editor_controller.js), which is a system test's to prove.
  class ViewerComponentTest < ViewComponent::TestCase
    setup do
      @owner = create_user!("viewer-owner")
      @library = create_library!(name: "Viewing", owner: @owner)
      skill_folder = create_skill!(library: @library, name: "test-skill", user: @owner)
      references = create_folder!(library: @library, parent: skill_folder, name: "references")
      create_note!(library: @library, folder: references, name: "DESIGN.md", body: "# Design", user: @owner)
      create_note!(library: @library, folder: references, name: "API.md", body: "# API", user: @owner)
      @skill = Skill.facade_from(skill_folder.reload)
    end

    def viewer_for(file_path, content, **options)
      path = "#{@skill.path}/#{file_path}"
      Files::ViewerComponent.new(
        file_path: path,
        file_content: content,
        source: Files::SkillFileSource.new(skill: @skill, file_path: path),
        **options
      )
    end

    # The rewriter as a notebook's markdown cell reaches it: the viewer is
    # positioned at `file_path` inside the skill, and the markdown is rendered
    # in that context. Returns the HTML so a test can read the hrefs out of it.
    def rewritten_links(file_path, markdown)
      component = viewer_for(file_path, markdown)
      # render_inline gives the component its view context, which the rewriter
      # needs for `helpers.render_markdown`.
      render_inline(component)
      Nokogiri::HTML::DocumentFragment.parse(component.render_markdown_with_links(markdown))
    end

    def assert_link_href(expected, fragment)
      assert_includes fragment.css("a[href]").map { it["href"] }, expected
    end

    # ── The mode toggle ───────────────────────────────────────────────────
    #
    # Preview vs source is a fact about how the viewer is drawing the bytes, so
    # the viewer builds the control: it renders it in its own path bar, and a
    # host page that drew the bar instead renders #mode_toggle_component there.
    # Both states are on screen, rather than one link named after wherever you
    # are not.

    def render_skill_file_with(file_path, content, **options)
      render_inline viewer_for(file_path, content, mode: :preview, **options)
    end

    test "the toggle names both states and marks the one being shown" do
      render_skill_file_with("data/rows.csv", "a,b\n1,2\n")

      assert_selector "[role=group][aria-label='View mode'] a", count: 2
      assert_selector "a[aria-current=true]", text: "Preview"
      assert_selector "a", text: "Source"
    end

    test "a viewer with no chrome leaves its toggle to the host's path bar" do
      render_skill_file_with("data/rows.csv", "a,b\n1,2\n", chrome: false)

      refute_selector "[data-turbo] .font-mono", text: "rows.csv"
      refute_selector "[role=group][aria-label='View mode']"
    end

    # A file's own JS runs, but in an opaque origin: allow-same-origin beside
    # allow-scripts would hand the page the app's cookies and its own sandbox.
    test "an HTML preview runs its scripts without the app's origin" do
      render_skill_file_with("page.html", "<script>1</script>")

      assert_selector "iframe[sandbox='allow-scripts']", visible: :all
      refute_selector "iframe[sandbox*='allow-same-origin']", visible: :all
    end

    test "a file with only one way of being read gets no toggle" do
      render_skill_file_with("scripts/run.py", "print('hi')\n")

      refute_selector "[role=group][aria-label='View mode']"
    end

    # Markdown reads one way everywhere — CodeMirror's styled source, the same
    # as a note's own page — so there is no second state to offer.
    test "markdown is source-only, so it gets no toggle" do
      render_skill_file_with("references/DESIGN.md", "# Design")

      refute_selector "[role=group][aria-label='View mode']"
      refute_selector ".prose"
    end

    test "show_mode_toggle: false withholds it" do
      render_skill_file_with("data/rows.csv", "a,b\n1,2\n", show_mode_toggle: false)

      refute_selector "[role=group][aria-label='View mode']"
    end

    test "rewrites a relative link in a root skill file to the in-tree file URL" do
      assert_link_href "/#{@library.slug}/test-skill/references/DESIGN.md", rewritten_links("SKILL.md", "See [design](references/DESIGN.md).")
    end

    test "resolves a sibling link relative to a nested file's directory" do
      assert_link_href "/#{@library.slug}/test-skill/references/API.md", rewritten_links("references/DESIGN.md", "See [api](API.md).")
    end

    test "resolves a parent-directory link with .. against the current file" do
      assert_link_href "/#{@library.slug}/test-skill/SKILL.md", rewritten_links("references/DESIGN.md", "Back to [skill](../SKILL.md).")
    end

    test "preserves a fragment when rewriting a relative link" do
      assert_link_href "/#{@library.slug}/test-skill/references/DESIGN.md#goals", rewritten_links("SKILL.md", "Jump to [section](references/DESIGN.md#goals).")
    end

    test "leaves external links untouched" do
      assert_link_href "https://example.com/docs", rewritten_links("SKILL.md", "Visit [site](https://example.com/docs).")
    end

    test "leaves app-absolute links untouched" do
      assert_link_href "/dashboard", rewritten_links("SKILL.md", "Go [home](/dashboard).")
    end

    test "leaves anchor-only links untouched" do
      assert_link_href "#top", rewritten_links("SKILL.md", "Jump to [top](#top).")
    end
  end
end
