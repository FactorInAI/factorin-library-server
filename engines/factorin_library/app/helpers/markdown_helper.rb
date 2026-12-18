# frozen_string_literal: true

module MarkdownHelper
  # Every option is spelled out: Commonmarker 3 leaves the GitHub extensions
  # and hard line breaks off by default, and a note written with tables, task
  # lists and single-newline lines has to render them.
  MARKDOWN_OPTIONS = {
    parse: {smart: true},
    render: {
      unsafe: true, # raw HTML passes through to the sanitizer below
      github_pre_lang: true,
      hardbreaks: true,
      escaped_char_spans: true
    },
    extension: {
      strikethrough: true,
      table: true,
      autolink: true,
      tasklist: true,
      shortcodes: true,
      header_ids: ""
    }
  }.freeze

  def render_markdown(text)
    return "" if text.blank?

    html = Commonmarker.to_html(text, options: MARKDOWN_OPTIONS)

    # Sanitize HTML to prevent XSS attacks
    # Allow safe HTML tags and attributes commonly used in markdown
    #
    # `img` is deliberately absent, so an image renders as nothing. What renders
    # here includes text an agent wrote, and an image URL is
    # requested the moment the page renders: a prompt injection could put data
    # in one and send it to whoever owns the host. The CodeMirror editor draws
    # library images (same-origin, access-checked) and never an absolute URL;
    # engines/factorin_library/vendor/codemirror/live_preview/images.js has the same rule.
    sanitize(html, tags: %w[p br strong em b i u a code pre blockquote h1 h2 h3 h4 h5 h6 ul ol li hr table thead tbody tr th td],
      attributes: %w[href title class])
  rescue => e
    Rails.logger.error("Markdown rendering failed: #{e.message}")
    simple_format(text) # Fallback to plain text with paragraphs
  end
end
