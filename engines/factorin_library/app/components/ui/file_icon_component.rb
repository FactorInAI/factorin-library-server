class Ui::FileIconComponent < FactorinLibrary::Component
  # mono: no hue at all, whatever the extension. The library's attachments wear
  # this: in the tree they sit beside blue notes and prompts, where a rainbow
  # of file types would make the attachments the loudest thing in the list. Where
  # every file is an extension icon, the hue is what tells a .rb from a .yml,
  # so a list of only files keeps it.
  #
  # It sets no size: like every icon it is --icon-size in ems of the text it
  # sits in, so beside a note's page or a folder in the same row it fills the
  # same box.
  def initialize(filename:, mono: false)
    extension = File.extname(filename).delete(".").downcase
    @icon_type = determine_icon_type(extension)
    @color = mono ? nil : EXTENSION_COLORS[extension]&.to_s
  end

  # A file type is a category, so it takes a hue from EXTENSION_COLORS — the one
  # thing the semantic tokens cannot say. Having no mapping is not a category:
  # it falls to `disabled-foreground`, which mirrors on its own and needs no
  # hand-written `dark:` half.
  def color_classes
    return "text-disabled-foreground" if @color.blank?

    base, value = @color.split("-")
    "text-#{base}-#{value} dark:text-#{base}-#{[value.to_i - 200, 100].max}"
  end

  # Phosphor glyph => the extensions that wear it (Ui::IconComponent).
  ICON_TYPES = {
    code: %w[rb py js ts jsx tsx html css scss sass yml yaml json xml go rs java kt swift php c cpp h hpp cs],
    image: %w[png jpg jpeg gif svg webp ico bmp tiff tif heic heif avif],
    video: %w[mp4 mov avi mkv webm flv wmv m4v ogv 3gp],
    speaker_high: %w[mp3 wav ogg flac aac m4a wma opus aiff],
    file: %w[md],
    file_text: %w[txt doc docx],
    table: %w[csv xls xlsx],
    file_code: %w[ipynb],
    file_pdf: %w[pdf],
    file_zip: %w[zip tar gz bz2 7z rar]
  }.freeze

  # Map file extensions to colors (Tailwind CSS classes)
  EXTENSION_COLORS = {
    "rb" => "red-600",
    "js" => "yellow-500",
    "ts" => "blue-600",
    "jsx" => "cyan-500",
    "tsx" => "cyan-600",
    "py" => "blue-500",
    "go" => "cyan-600",
    "rs" => "orange-600",
    "java" => "red-500",
    "kt" => "purple-600",
    "swift" => "orange-500",
    "php" => "indigo-600",
    "c" => "blue-700",
    "cpp" => "blue-700",
    "cs" => "green-600",
    "html" => "orange-500",
    "css" => "blue-500",
    "scss" => "pink-500",
    "sass" => "pink-600",
    "yml" => "red-500",
    "yaml" => "red-500",
    "json" => "yellow-600",
    "xml" => "green-500",
    # Deliberately absent, so a .md here falls to the default gray: blue is the
    # note's color, and this icon is what a file gets when it is *not* one —
    # a skill's support file, a file in a fileset, an attachment. Coloring both
    # blue would make the two look like the same thing.
    "txt" => "gray-500",
    "pdf" => "red-600",
    "png" => "green-500",
    "jpg" => "yellow-500",
    "jpeg" => "yellow-500",
    "gif" => "purple-500",
    "svg" => "orange-500",
    "webp" => "green-600",
    "heic" => "blue-500",
    "heif" => "blue-500",
    "avif" => "teal-500",
    "csv" => "green-600",
    "ipynb" => "orange-600",
    "mp4" => "violet-600",
    "mov" => "violet-500",
    "avi" => "violet-400",
    "mkv" => "purple-600",
    "webm" => "purple-500",
    "mp3" => "pink-600",
    "wav" => "pink-500",
    "ogg" => "pink-400",
    "flac" => "rose-600",
    "aac" => "rose-500",
    "m4a" => "rose-400",
    "zip" => "amber-600",
    "tar" => "amber-500",
    "gz" => "amber-500",
    "7z" => "amber-600",
    "rar" => "amber-600"
  }.freeze

  private

  def determine_icon_type(extension)
    ICON_TYPES.each do |type, extensions|
      return type if extensions.include?(extension)
    end
    :file
  end
end
