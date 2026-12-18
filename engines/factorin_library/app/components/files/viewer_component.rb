# frozen_string_literal: true

# Read-only file viewer supporting two display modes.
#
# Modes:
#   :view    — Read-only code viewer (code-highlight Stimulus controller)
#   :preview — Type-appropriate preview (rendered Markdown, image, PDF, etc.)
#
# Switching between them is Files::ViewModeToggleComponent (see
# #mode_toggle_component) — a nil view_url or preview_url is how a file with
# only one reading ends up with no toggle. Callers link :edit to the
# edit controller action, which renders the appropriate form component directly.
#
# Where the file's URLs go is its `source:`'s answer: Files::AttachmentSource
# for an attachment, Files::SkillFileSource for a file in a skill, or a
# caller's own for a file kept somewhere else. A source answers
#
#   download_url(binary:)  the bytes, or nil (binary: whether the file is one)
#   mode_url(mode)         this file read in :view or :preview
#   edit_url               its edit page, or nil
#   editable?              whether its bytes are this library's to edit
#   tree_path              the file's path in a tree whose relative links
#                          resolve inside it, or nil
#   tree_url(path)         the page of another file in that tree
#   item                   its content item, for the path bar's icon, or nil
#   mono?                  whether its icon wears no extension hue
#
# A caller draws a notice above the file in `banner`.
class Files::ViewerComponent < FactorinLibrary::Component
  include FilePreviewHelper

  renders_one :banner

  def initialize(
    file_path:,
    source:,
    file_content: nil,
    file_size: 0,
    mode: :view,
    show_mode_toggle: true,
    viewer_editable: false,
    chrome: true
  )
    @file_path = file_path
    @source = source
    @file_content = file_content
    @file_size = file_size.to_i
    @mode_hint = mode.to_sym
    @show_mode_toggle = show_mode_toggle
    @viewer_editable = viewer_editable
    @chrome = chrome
  end

  attr_reader :file_path, :source, :file_content, :file_size, :mode_hint,
    :show_mode_toggle, :viewer_editable

  def mode
    if FilePreviewHelper::PREVIEW_ONLY_TYPES.include?(preview_type)
      :preview
    elsif FilePreviewHelper::VIEW_ONLY_TYPES.include?(preview_type)
      :view
    else
      mode_hint
    end
  end

  # Whether this viewer draws its own surroundings — the path bar and, with it,
  # the size and the mode/download actions.
  #
  # False when something above has already drawn them. Embedded in a content
  # item form that is the case: the form has its own path bar, and a second one
  # inside the panel stacks two identical strips on top of each other. The
  # host then renders #mode_toggle_component in its own bar.
  def chrome? = @chrome

  # Every attachment has an edit page — a PNG still has a name and a folder to
  # change, even with no body to type into. What its bytes are decides the
  # panel, not whether the page exists (ContentItems::PageComponent
  # #editable_as_text?). The viewer flag is ContentAccess#editable?, so an
  # attachment under a mirror offers no edit; the source says whether the
  # bytes are the library's at all.
  def editable? = !!source.editable?

  # The template strips download=true from this URL to get the inline form the
  # <img> and <iframe> previews need.
  def download_url = source.download_url(binary: binary_preview_type?(preview_type))

  def view_url
    return nil if FilePreviewHelper::PREVIEW_ONLY_TYPES.include?(preview_type)

    source.mode_url(:view)
  end

  def preview_url
    return nil if FilePreviewHelper::PREVIEW_ONLY_TYPES.include?(preview_type)
    return nil if FilePreviewHelper::VIEW_ONLY_TYPES.include?(preview_type)

    source.mode_url(:preview)
  end

  def edit_url
    return nil unless editable?

    source.edit_url
  end

  def language
    codemirror_language(filename)
  end

  def preview_type
    preview_type_for(file_path)
  end

  def filename
    File.basename(file_path)
  end

  def too_large?
    return false if FilePreviewHelper::PREVIEW_ONLY_TYPES.include?(preview_type)
    file_size > max_preview_size
  end

  def display_file_size
    file_size.positive? ? file_size : nil
  end

  def show_mode_toggle? = show_mode_toggle

  # Preview vs source, as a control that shows both. Rendered in the path bar
  # — this viewer's own when it draws one, the host page's when it does not —
  # so the control sits beside Edit and Download wherever the file is shown,
  # rather than floating over a pane whose content nobody has written yet.
  #
  # nil when either URL is missing, which is how a PNG (no source) and a .py
  # (no separate rendering) end up with no toggle.
  def mode_toggle_component
    return nil unless show_mode_toggle?

    toggle = Files::ViewModeToggleComponent.new(mode: mode, view_url: view_url, preview_url: preview_url)
    toggle if toggle.render?
  end

  def mode_toggle
    toggle = mode_toggle_component
    render toggle if toggle
  end

  # Renders markdown to HTML, then rewrites relative links so they resolve
  # *within* the tree the file is in (a skill folder, or a tree its source
  # keeps), where the source names one.
  #
  # A relative link such as `references/DESIGN.md` is resolved against the
  # current file's directory and re-pointed at the matching file in the same
  # tree. External, app-absolute, and anchor-only links are left untouched,
  # and a file in no tree falls back to a plain render. This is a best-effort
  # UI convenience — well-formed links land on the right file; it does not go
  # through ContentLinkResolver (a tree is self-contained).
  def render_markdown_with_links(content)
    html = helpers.render_markdown(content)
    return html unless tree_scoped?

    fragment = Nokogiri::HTML::DocumentFragment.parse(html.to_s)
    fragment.css("a[href]").each do |anchor|
      resolved = resolved_link_url(anchor["href"])
      anchor["href"] = resolved if resolved
    end
    fragment.to_html.html_safe
  end

  private

  # True when the file sits in a self-contained tree whose relative links can
  # be resolved internally.
  def tree_scoped? = !source.tree_path.nil?

  def current_tree_path = source.tree_path.to_s

  # Returns an in-app URL for a relative markdown link resolved within the current
  # tree, or nil to leave the original href untouched (anchor-only, app-absolute,
  # external, or unresolvable).
  def resolved_link_url(href)
    href = href.to_s
    return nil if href.blank?
    return nil if href.start_with?("#", "/", "~") # anchor, app-absolute, home
    return nil if href.match?(%r{\A[a-z][a-z0-9+.-]*:}i) # scheme: http:, mailto:, etc.

    target, _, fragment = href.partition("#")
    path, _, query = target.partition("?")
    resolved = normalize_tree_path(path)
    return nil if resolved.nil?

    url = source.tree_url(resolved)
    return nil if url.nil?

    url += (url.include?("?") ? "&" : "?") + query if query.present?
    url += "##{fragment}" if fragment.present?
    url
  end

  # Resolve a relative link target against the current file's directory,
  # collapsing "." and ".." segments. Anchored at an absolute root so the host
  # filesystem is never consulted; targets that climb past the root are clamped
  # to it (best-effort — broken links are the author's responsibility).
  def normalize_tree_path(target)
    return nil if target.blank?

    dir = File.dirname(current_tree_path)
    base = (dir == ".") ? "/" : "/#{dir}"
    File.expand_path(target, base).delete_prefix("/").presence
  end

  def csv_rows
    require "csv"
    CSV.parse(file_content.to_s.lines.first(200).join, headers: true)
  rescue CSV::MalformedCSVError
    nil
  end

  def notebook_cells
    JSON.parse(file_content.to_s)["cells"]
  rescue JSON::ParserError, NoMethodError, TypeError
    nil
  end
end
