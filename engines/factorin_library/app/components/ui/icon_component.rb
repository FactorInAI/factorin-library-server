# frozen_string_literal: true

# One glyph, written inline as an <svg>. A caller names the glyph and never
# the set it comes from, so the set can change without touching a page.
#
#   Ui::IconComponent.new(:check)
#   Ui::IconComponent.new(:check_circle, class: "size-5 text-success")
#   Ui::IconComponent.new(:spinner, spin: true, class: "size-4 text-info")
#   Ui::IconComponent.new(:x, label: "Close")
#
# The glyphs are Phosphor's (@phosphor-icons/core 2.1.1, MIT), vendored in
# vendor/phosphor/svg by bin/vendor-phosphor, one drawing per name, so a name
# always looks the same: filled for a thing or a state, a line for an action a
# person takes (GLYPHS says which, and why). A name with underscores is
# the Phosphor name with hyphens (`:check_circle` is `check-circle`). The
# composites in vendor/phosphor/composite (`:file_check`, `:file_x`,
# `:spinner`) are ours, drawn from Phosphor's; their two parts are colored by
# `--icon-primary` and `--icon-secondary` (see its README).
#
# Every glyph is on a 256 x 256 canvas and filled with currentColor, so it
# takes the text color of where it sits. Without a size class it is
# `--icon-size` square (tokens.css), in ems of the text beside it, and sits on
# the text's baseline like a letter. Phosphor's drawings leave room around
# them on their canvas, so that size is a little over 1em; it is the one setting for how large an icon reads in text. An unknown
# name raises: a typo is a missing icon nobody notices until it ships.
class Ui::IconComponent < FactorinLibrary::Component
  ROOT = File.expand_path("../../../vendor/phosphor", __dir__)

  INLINE = "inline-block shrink-0"
  # --icon-size square, set down so its center stays where a 1em glyph's
  # would be, an eighth of an em under the x-height's, whatever the size.
  DEFAULT_SIZE_CLASS = "size-(--icon-size) align-[calc(-0.125em_-_(var(--icon-size)_-_1em)_/_2)]"
  # A caller's own size draws the glyph in that box, set down as a 1em one.
  SIZED_ALIGN_CLASS = "align-[-0.125em]"
  SIZE_TOKEN = /(?:\A|\s)(?:size|w|h)-/

  class UnknownIcon < ArgumentError; end

  def self.path_for(name)
    file = name.to_s.tr("_", "-")
    composite = File.join(ROOT, "composite", "#{file}.svg")
    return composite if File.exist?(composite)

    File.join(ROOT, "svg", "#{file}.svg")
  end

  # The SVG's attributes and children, read once per glyph: everything
  # between <svg ...> and </svg>, plus its viewBox.
  def self.glyph(name)
    key = name.to_s
    cache = (@glyphs ||= {})
    return cache[key] if cache.key?(key) && cache_glyphs?

    path = path_for(name)
    raise UnknownIcon, "no icon #{name.inspect} (add it to vendor/phosphor/GLYPHS and run bin/vendor-phosphor)" unless File.exist?(path)

    source = File.read(path)
    cache[key] = {
      view_box: source[/viewBox="([^"]+)"/, 1] || "0 0 256 256",
      inner: source[%r{<svg[^>]*>(.*)</svg>}m, 1].to_s.strip
    }.freeze
  end

  def self.cache_glyphs?
    !defined?(Rails) || !Rails.env.development?
  end

  def initialize(name, class: nil, spin: false, label: nil)
    @name = name
    @class = binding.local_variable_get(:class)
    @spin = spin
    @label = label
  end

  def call
    glyph = self.class.glyph(@name)
    tag.svg(unique_ids(glyph[:inner]).html_safe,
      xmlns: "http://www.w3.org/2000/svg",
      viewBox: glyph[:view_box],
      fill: "currentColor",
      class: svg_classes,
      data: {icon: @name.to_s.tr("_", "-")},
      role: (@label ? "img" : nil),
      aria: (@label ? {label: @label} : {hidden: "true"}),
      focusable: "false")
  end

  # A composite's knockout is a <mask> it refers to by id, and an id is the
  # document's: with two copies on a page, every copy would draw through the
  # first one's, and through nothing where that copy sits in a hidden row.
  # So each copy's ids are its own.
  def unique_ids(inner)
    return inner unless inner.include?(' id="')

    suffix = SecureRandom.alphanumeric(8)
    inner.gsub(/(?<=id="|url\(#)[\w-]+/) { |id| "#{id}-#{suffix}" }
  end

  def svg_classes
    sized = @class.to_s.match?(SIZE_TOKEN)
    class_names(INLINE, sized ? SIZED_ALIGN_CLASS : DEFAULT_SIZE_CLASS, @class, "animate-spin": @spin)
  end
end
