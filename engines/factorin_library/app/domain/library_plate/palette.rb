# frozen_string_literal: true

# The plate's colors (LibraryPlate), the one place they are written.
#
# On a plate color means a folder and nothing else: a spectrum once around
# the wheel, every slice at one lightness and one chroma in OKLCH, so no
# folder reads louder than another, and lighter on the dark plate. The ink,
# the paper and the hairlines are the theme's own tokens, which the drawing
# reads from the page (library_plate_controller.js), so nothing else here is
# a color.
class LibraryPlate
  module Palette
    # Where the spectrum starts, in degrees of OKLCH hue, and the lightness
    # and chroma of every slice in each theme.
    HUE_START = 250
    SPECTRUM = {
      light: {lightness: 0.58, chroma: 0.17},
      dark: {lightness: 0.76, chroma: 0.15}
    }.freeze

    THEMES = SPECTRUM.keys.freeze

    module_function

    # The color of slice `index` of `count` in `theme`, as #rrggbb.
    def slice_color(index, count, theme)
      spectrum = SPECTRUM.fetch(theme)
      hue = (HUE_START + 360.0 * index / [count, 1].max) % 360
      oklch_hex(spectrum[:lightness], spectrum[:chroma], hue)
    end

    # An OKLCH color as sRGB hex, clipped into the gamut channel by channel.
    def oklch_hex(lightness, chroma, hue)
      a = chroma * Math.cos(hue * Math::PI / 180)
      b = chroma * Math.sin(hue * Math::PI / 180)
      l_ = lightness + 0.3963377774 * a + 0.2158037573 * b
      m_ = lightness - 0.1055613458 * a - 0.0638541728 * b
      s_ = lightness - 0.0894841775 * a - 1.2914855480 * b
      l, m, s = l_**3, m_**3, s_**3
      linear = [
        4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
      ]
      "#" + linear.map { |c| format("%02x", (encode(c.clamp(0.0, 1.0)) * 255).round) }.join
    end

    def encode(channel)
      (channel <= 0.0031308) ? 12.92 * channel : 1.055 * channel**(1 / 2.4) - 0.055
    end
  end
end
