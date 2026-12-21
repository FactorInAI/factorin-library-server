# frozen_string_literal: true

require "zlib"

# Where everything on a library's plate goes (LibraryPlate): the growth
# wheel, worked out once as plain numbers on a square of SIZE, which the
# drawing reads for the page, the image and every frame of the video
# (library_plate_controller.js).
#
#   slices  a group of files each: the library's top level, each folder at
#           the root, and the skills, as wide as their share of the files,
#           the weightiest first, clockwise from the opening
#   rings   a year written each, oldest inside, each ring's area in
#           proportion to what was written that year (WrittenAt)
#   dots    a file each, in its slice and its year, sized by its weight,
#           the weightiest in the middle of its slice
#   links   a curve each, leaving the rings' inner edge at each file's angle
#           and bundled through the middle
#
# A file's weight is its links and the log of its edits (#weight): a link is
# another file leaning on it, an edit someone coming back to it, and the log
# keeps a file rewritten forty times from outweighing every link. A slice's
# weight is its files', each counting one besides, so a slice of files
# nobody links or edits is still weighed by how many it holds.
#
# Angles are degrees clockwise from the opening, the gap where the year
# scale stands, with a narrower gap between slices. The opening is turned
# ROTATION degrees from the top, toward the heading's corner, so the
# narrowest slices, which close the turn, hang below the heading rather
# than beside it.
class LibraryPlate
  class Layout
    SIZE = 1080
    CENTER_X = 540.0
    CENTER_Y = 540.0
    # The rings' outer radius, smaller where names stand at the rim. The
    # inner one is a share of it, inside which the links bundle.
    OUTER = {false => 410.0, true => 380.0}.freeze
    INNER_SHARE = 0.55
    # How far toward the center a link between opposite files is pulled: 0
    # through it, 1 not at all. Files nearer each other pull less, so a link
    # inside one slice is a shallow arc and not a hairpin to the middle.
    BUNDLE = 0.18
    # How far inside the rings a link leaves, in pixels.
    LINK_INSET = 3.0
    # How wide the opening is, and where it stands, in degrees clockwise
    # from the top: about twenty to eleven.
    OPENING = 16.0
    ROTATION = -40.0
    SLICE_GAP = 1.6
    MIN_SLICE = 2.4
    # The most slices the turn holds, each MIN_SLICE wide with its gap.
    # Past it, the smallest groups share one last slice.
    MAX_SLICES = ((360 - OPENING + SLICE_GAP) / (MIN_SLICE + SLICE_GAP)).floor
    # A dot's radius: base × (1 + DOT_GROWTH × √weight), at most DOT_MAX
    # bases, and never more than the room its place on the grid leaves. The
    # base is what makes the dots together cover DOT_COVERAGE of the rings,
    # within DOT_BASE, so a new library's few files still read and a large
    # one's do not crowd.
    DOT_COVERAGE = 0.05
    DOT_BASE = (2.4..9.0)
    DOT_GROWTH = 0.45
    DOT_MAX = 3.0
    # The most links drawn; past it, those between the most linked files.
    LINK_LIMIT = 3000
    # Every slice is named when names are on: the narrowest, MIN_SLICE with
    # its gap, leaves room for a line of the rim's type beside its
    # neighbor's. How far past the rim a name starts, in pixels.
    LABEL_OFFSET = 14.0
    LABEL_LENGTH = 22
    # The least room, in pixels, between two years on the scale.
    YEAR_SPACING = 15.0

    Slice = Data.define(:index, :key, :name, :start, :finish, :count, :light, :dark, :label)
    Ring = Data.define(:year, :inner, :outer, :labeled)
    Dot = Data.define(:x, :y, :r, :slice, :ring, :attachment, :angle)
    Link = Data.define(:points, :from, :to)
    Label = Data.define(:x, :y, :rotate, :anchor, :text)

    # groups: [{key:, name:, ids: [...]}], weighed into the order the slices
    #         go round; equal ones keep the order given
    # files:  {id => {year:, attachment:, links:, edits:}}, edits optional
    # links:  [[from_id, to_id]], each pair once
    # names:  whether the slices' names stand at the rim
    # rest_name: the name of the slice the smallest groups share, past
    #         MAX_SLICES
    def initialize(groups:, files:, links:, names: false, rest_name: nil)
      @files = files
      @groups = fold(order(groups.reject { it[:ids].empty? }), rest_name)
      @links = links
      @names = names
      @outer = OUTER.fetch(names)
      @inner = @outer * INNER_SHARE
    end

    attr_reader :outer, :inner

    def slices = @slices ||= build_slices

    def rings = @rings ||= build_rings

    def dots = placed_dots.values

    def plate_links = @plate_links ||= build_links

    # Everything the drawing needs, as JSON reads it.
    def as_json(*)
      {
        size: SIZE, center: [CENTER_X, CENTER_Y], outer: outer.round(2), inner: inner.round(2), opening: OPENING, rotation: ROTATION,
        slices: slices.map { |s| s.to_h.merge(start: s.start.round(3), finish: s.finish.round(3), label: s.label&.to_h) },
        rings: rings.map { |r| r.to_h.merge(inner: r.inner.round(2), outer: r.outer.round(2)) },
        # [x, y, r, slice, ring, attachment (0 or 1)], compactly: a dot a file.
        dots: dots.map { |d| [d.x.round(1), d.y.round(1), d.r.round(2), d.slice, d.ring, d.attachment ? 1 : 0] },
        # [x0, y0, c1x, c1y, c2x, c2y, x1, y1, from slice, to slice]: a cubic curve a link.
        links: plate_links.map { |l| l.points.map { it.round(1) } + [l.from, l.to] }
      }
    end

    private

    # A file's weight (see the head of the class).
    def weight(file) = file[:links] + Math.log2(1 + file.fetch(:edits, 0))

    # The groups, weightiest first.
    def order(groups)
      groups.each_with_index.sort_by { |group, index| [-group[:ids].sum { 1 + weight(@files[it]) }, index] }.map(&:first)
    end

    # The groups, the lightest root folders folded into one last slice where
    # there are more than the turn holds, as the skills share one, so no
    # slice is drawn over another. The top level and the skills are never
    # folded.
    def fold(groups, rest_name)
      return groups if groups.size <= MAX_SLICES

      folders = groups.reject { %i[top skills].include?(it[:key]) }
      room = MAX_SLICES - 1 - (groups.size - folders.size)
      folded = folders.drop(room)
      gone = folded.map { it[:key] }.to_set
      groups.reject { gone.include?(it[:key]) } + [{key: :rest, name: rest_name, ids: folded.flat_map { it[:ids] }}]
    end

    # The point at `radius` from the center and `angle` from the opening.
    def polar(radius, angle)
      radians = (angle + ROTATION) * Math::PI / 180
      [CENTER_X + radius * Math.sin(radians), CENTER_Y - radius * Math.cos(radians)]
    end

    # Each group's share of the files, of the turn the opening leaves, none
    # under MIN_SLICE: those are raised to it and the rest share what is
    # left in proportion.
    def build_slices
      count = @groups.size
      return [] if count.zero?

      room = 360.0 - OPENING - SLICE_GAP * (count - 1)
      sizes = @groups.map { it[:ids].size.to_f }
      widths = widths_for(sizes, room)
      angle = OPENING / 2
      @groups.each_with_index.map do |group, index|
        start = angle
        finish = start + widths[index]
        angle = finish + SLICE_GAP
        Slice.new(index: index, key: group[:key].to_s, name: group[:name], start: start, finish: finish,
          count: group[:ids].size, light: Palette.slice_color(index, count, :light),
          dark: Palette.slice_color(index, count, :dark), label: label_for(group[:name], start, finish))
      end
    end

    def widths_for(sizes, room)
      fixed = Array.new(sizes.size, false)
      loop do
        free_room = room - fixed.count(true) * MIN_SLICE
        free_total = sizes.each_with_index.sum { |size, i| fixed[i] ? 0 : size }
        widths = sizes.each_with_index.map { |size, i| fixed[i] ? MIN_SLICE : free_room * size / free_total }
        under = widths.each_index.select { |i| !fixed[i] && widths[i] < MIN_SLICE }
        return widths if under.empty? || fixed.all?

        under.each { fixed[it] = true }
      end
    end

    # A slice's name at the rim, along the radius, reading outward on the
    # plate's right half and turned to read outward on its left; the drawing
    # sets it along the rim instead where it fits the slice. Nil where names
    # are off.
    def label_for(name, start, finish)
      return nil unless @names && name.present?

      middle = (start + finish) / 2
      x, y = polar(@outer + LABEL_OFFSET, middle)
      screen = (middle + ROTATION) % 360
      right = screen <= 180
      Label.new(x: x.round(1), y: y.round(1), rotate: (right ? screen - 90 : screen - 270).round(2),
        anchor: right ? "start" : "end", text: name.truncate(LABEL_LENGTH, omission: "…"))
    end

    # The years written, oldest first, each a ring whose area is the share
    # of the files written that year. A year is labeled on the scale where
    # it clears the one before.
    def build_rings
      counts = @files.values.group_by { it[:year] }.transform_values(&:size).sort.to_h
      total = counts.values.sum.to_f
      return [] if total.zero?

      written = 0
      last_label = nil
      counts.map do |year, count|
        inner = radius_at(written / total)
        written += count
        outer = radius_at(written / total)
        middle = (inner + outer) / 2
        labeled = last_label.nil? || middle - last_label >= YEAR_SPACING
        last_label = middle if labeled
        Ring.new(year: year, inner: inner, outer: outer, labeled: labeled)
      end
    end

    def radius_at(share) = Math.sqrt(@inner**2 + (@outer**2 - @inner**2) * share)

    # One dot a file, placed in its slice and its ring on a grid shaped to
    # the cell, the weightiest nearest the middle of the slice, nudged off
    # the grid by an amount fixed by the file's id, so the same library
    # draws the same plate.
    def build_dots
      ring_of = rings.each_with_index.to_h { |ring, i| [ring.year, i] }
      @dot_base = dot_base
      placed = {}
      slices.each do |slice|
        ids = @groups[slice.index][:ids]
        ids.group_by { ring_of[@files[it][:year]] }.each do |ring_index, cell_ids|
          place_cell(slice, rings[ring_index], ring_index, cell_ids, placed)
        end
      end
      placed
    end

    def place_cell(slice, ring, ring_index, ids, placed)
      ids = ids.sort_by { [-weight(@files[it]), it.to_s] }
      sweep = slice.finish - slice.start
      middle_radius = (ring.inner + ring.outer) / 2
      width = sweep * Math::PI / 180 * middle_radius
      height = ring.outer - ring.inner
      columns = [Math.sqrt(ids.size * width / height).ceil, 1].max
      rows = (ids.size / columns.to_f).ceil
      columns = (ids.size / rows.to_f).ceil
      room = [width / columns, height / rows].min
      cells = rows.times.flat_map { |row| columns.times.map { |column| [row, column] } }
      cells = cells.sort_by { |row, column| [((column + 0.5) / columns - 0.5).abs + 0.35 * ((row + 0.5) / rows - 0.5).abs, row, column] }

      ids.zip(cells).each do |id, (row, column)|
        jitter = Random.new(Zlib.crc32(id.to_s))
        angle = slice.start + sweep * (column + 0.5 + (jitter.rand - 0.5) * 0.4) / columns
        radius = ring.inner + height * (row + 0.5 + (jitter.rand - 0.5) * 0.4) / rows
        x, y = polar(radius, angle)
        file = @files[id]
        r = [@dot_base * [1 + DOT_GROWTH * Math.sqrt(weight(file)), DOT_MAX].min, room * 0.46].min
        placed[id] = Dot.new(x: x, y: y, r: [r, 0.6].max, slice: slice.index, ring: ring_index,
          attachment: !!file[:attachment], angle: angle)
      end
    end

    # The radius of a dot of no weight, so the dots together cover
    # DOT_COVERAGE of the rings' area.
    def dot_base
      sweep = slices.sum { it.finish - it.start }
      area = Math::PI * (@outer**2 - @inner**2) * sweep / 360
      weights = @files.values.sum { [1 + DOT_GROWTH * Math.sqrt(weight(it)), DOT_MAX].min**2 }
      return DOT_BASE.min if weights.zero?

      Math.sqrt(DOT_COVERAGE * area / (Math::PI * weights)).clamp(DOT_BASE)
    end

    # Each link between two placed files, as a cubic curve from just inside
    # the rings at one file's angle to the other's, its control points pulled
    # toward the center the more, the further apart the two files are.
    def build_links
      placed = placed_dots
      drawn = @links.select { |from, to| from != to && placed[from] && placed[to] }
      drawn = drawn.max_by(LINK_LIMIT) { |from, to| @files[from][:links] + @files[to][:links] } if drawn.size > LINK_LIMIT
      drawn.map do |from, to|
        a = placed[from]
        b = placed[to]
        edge = @inner - LINK_INSET
        apart = ((a.angle - b.angle).abs % 360).then { [it, 360 - it].min } / 180.0
        pull = edge * (BUNDLE + (1 - BUNDLE) * (1 - apart)**1.5)
        Link.new(points: [*polar(edge, a.angle), *polar(pull, a.angle),
          *polar(pull, b.angle), *polar(edge, b.angle)], from: a.slice, to: b.slice)
      end
    end

    def placed_dots = @placed_dots ||= build_dots
  end
end
