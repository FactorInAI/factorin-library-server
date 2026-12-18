# Helper for file preview functionality
module FilePreviewHelper
  CODE_EXTENSIONS = %w[
    rb py js ts jsx tsx html erb css scss sass yml yaml json xml go rs java kt swift php c cpp h hpp cs sh bash sql
    toml ini conf
  ].freeze

  MARKDOWN_EXTENSIONS = %w[md markdown].freeze
  IMAGE_EXTENSIONS = %w[jpg jpeg png gif svg webp bmp].freeze
  PDF_EXTENSIONS = %w[pdf].freeze
  CSV_EXTENSIONS = %w[csv tsv].freeze
  NOTEBOOK_EXTENSIONS = %w[ipynb].freeze
  HTML_EXTENSIONS = %w[html htm].freeze
  OFFICE_EXTENSIONS = %w[xls xlsx doc docx ppt pptx odt ods odp].freeze
  AUDIO_EXTENSIONS = %w[mp3 wav ogg aac flac m4a opus].freeze
  VIDEO_EXTENSIONS = %w[mp4 webm ogv mov avi mkv].freeze

  # Forced into :preview mode; mode-preference cookie is never written; not browser-editable.
  PREVIEW_ONLY_TYPES = %i[image pdf office audio video].freeze

  # Past this, a file's body is not sent to the browser at all — nobody reads
  # the top of a 10 MB log in a preview pane, and the page would carry every
  # byte of it. Lives here, beside PREVIEW_ONLY_TYPES, because the two are one
  # decision: whether to load this file's text.
  # (FactorinLibrary.config.preview_max_bytes, the library's limit.)
  def self.max_preview_size = FactorinLibrary.config.preview_max_bytes

  def max_preview_size = FilePreviewHelper.max_preview_size

  # Forced into :view mode (CodeMirror); no meaningful rendered preview exists.
  #
  # Markdown is here on purpose. A rendered preview would wear the app's own
  # typography, so a person's prose would read as part of the chrome rather
  # than as their content — and look different from the same markdown on a
  # note's page, which is CodeMirror's styled source. One rendering for markdown
  # everywhere, so there is no toggle to offer.
  VIEW_ONLY_TYPES = %i[code text markdown].freeze

  # Map file extensions to CodeMirror language names
  LANGUAGE_MAP = {
    "rb" => "ruby",
    "py" => "python",
    "js" => "javascript",
    "ts" => "typescript",
    "jsx" => "jsx",
    "tsx" => "tsx",
    "html" => "html",
    "htm" => "html",
    "erb" => "erb",
    "css" => "css",
    "scss" => "scss",
    "sass" => "sass",
    "yml" => "yaml",
    "yaml" => "yaml",
    "json" => "json",
    "xml" => "xml",
    "md" => "markdown",
    "markdown" => "markdown",
    "go" => "go",
    "rs" => "rust",
    "java" => "java",
    "kt" => "kotlin",
    "swift" => "swift",
    "php" => "php",
    "c" => "c",
    "cpp" => "cpp",
    "h" => "c",
    "hpp" => "cpp",
    "cs" => "csharp",
    "sh" => "bash",
    "bash" => "bash",
    "sql" => "sql",
    "dockerfile" => "docker"
  }.freeze

  # Determine preview type for a given path
  # @return [Symbol] one of :code, :markdown, :image, :pdf, :csv, :notebook, :html, :text
  def preview_type_for(path)
    filename = File.basename(path.to_s)
    ext = File.extname(filename).delete(".").downcase
    ext = "dockerfile" if filename.downcase == "dockerfile"

    return :markdown if MARKDOWN_EXTENSIONS.include?(ext)
    return :image if IMAGE_EXTENSIONS.include?(ext)
    return :pdf if PDF_EXTENSIONS.include?(ext)
    return :csv if CSV_EXTENSIONS.include?(ext)
    return :notebook if NOTEBOOK_EXTENSIONS.include?(ext)
    return :html if HTML_EXTENSIONS.include?(ext)
    return :office if OFFICE_EXTENSIONS.include?(ext)
    return :audio if AUDIO_EXTENSIONS.include?(ext)
    return :video if VIDEO_EXTENSIONS.include?(ext)
    return :code if CODE_EXTENSIONS.include?(ext)

    :text
  end

  def binary_preview_type?(type)
    %i[image pdf html office audio video].include?(type)
  end

  # Get the CodeMirror language name for a file
  # @param filename [String] The file name
  # @return [String] The language name (e.g., 'ruby', 'javascript')
  def codemirror_language(filename)
    extension = File.extname(filename).delete(".").downcase

    # Handle special cases
    extension = "dockerfile" if filename.to_s.downcase == "dockerfile"

    LANGUAGE_MAP[extension] || ""
  end
end
