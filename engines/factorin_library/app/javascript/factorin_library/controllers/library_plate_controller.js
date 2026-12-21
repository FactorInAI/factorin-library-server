import { Controller } from "@hotwired/stimulus"
import { t } from "factorin_library/i18n"

// A library's plate, the growth wheel: the one drawing behind the page's still
// picture and its hover, the image it downloads and every frame of the video.
// The server works out where everything goes (LibraryPlate::Layout) and hands
// it over as a value; this only draws it, on a 1080 square, in the page's own
// theme and type.
//
//   <div data-controller="library-plate"
//        data-library-plate-plate-value='{"number":1,"plain":{…},"named":{…},…}'>
//     <canvas data-library-plate-target="canvas" tabindex="0"
//             data-action="mousemove->library-plate#hover keydown->library-plate#key"></canvas>
//     <button data-action="library-plate#downloadImage">Download image</button>
//   </div>
//
// On the page the wheel is still. Hovering a folder's slice, or arrowing to it
// on the focused plate, lights it: its links in its color and the rest dimmed.
// Only the video moves: the rings grow year by year, the links draw in, each
// slice lights in turn and the figure fades to the empty plate it began on, so
// the loop has no seam.
const SIZE = 1080
const IMAGE_SCALE = 2
const FPS = 30
// The most frames the encoder may hold before drawing waits for it, so a
// slow encoder never has the whole loop's frames in memory at once.
const ENCODE_QUEUE = 8

// The loop, in seconds: the rings grow, the links draw in over the end of it,
// each slice is lit for LIGHT (LIGHT_EDGE to come up and as long to go down),
// fewer seconds each past LIGHTING seconds in all but never under LIGHT_MIN,
// then the figure fades.
const GROW = 5.4
const LINKS_IN = 1.0
const LIGHT = 1.4
const LIGHT_MIN = 0.9
const LIGHT_EDGE = 0.25
const LIGHTING = 28
const FADE = 1.6

// The card around the wheel, in plate pixels. The wheel takes the middle
// of the square, as large as it goes, and the words take what it leaves:
// the heading top left, the stats bottom left, the key bottom right and the
// credit under the key, the stats and the credit ending on one line, each
// kept clear of the wheel and its names.
const RULE_INSET = 20.5
const MARGIN = 57
const RIGHT = SIZE - MARGIN
const BOTTOM = SIZE - MARGIN - 5
// Every size is for a plate seen small, in a feed, where the 1080 square is
// a few hundred pixels wide.
const TITLE_MAX = 56
const TITLE_MIN = 28
const DATE_SIZE = 18
const LABEL_SIZE = 18
const YEAR_SIZE = 14
const CARTOUCHE_SIZE = 16
const KEY_SIZE = 19
const KEY_LINE = 32
const BRAND_SIZE = 26
const MARK_SIZE = 24
// How far above the credit the key's last line stands; with the credit
// off, the key drops onto the stats' last line.
const KEY_OVER_CREDIT = 66
// The credit is the plate's signature, not part of the key: a hairline
// this far above its baseline sets it apart.
const CREDIT_RULE = 42

// The stats at their largest, three of them; more are set smaller.
const STAT_SIZE = 64
const STAT_LABEL_SIZE = 28
const STAT_LINE = 68
// How wide, in degrees at most, the fade is where two slices' washes meet,
// centered on the gap between them so the two cross and no gap shows, and
// how strong a wash is at its strongest.
const WASH_FEATHER = 9
const WASH = 0.07
// The names stand in a band this far past the rim, along it where a name
// fits its slice and outward from it where it does not; the corners keep
// clear of the band by CORNER_CLEAR.
const LABEL_GAP = 10
const LABEL_BAND = 26
const CORNER_CLEAR = 12
// How far an outward name keeps from the words in the corners; one that
// would run into them is cut short. A name is set along the rim only where
// it fits its slice's arc with RIM_SLACK to spare.
const LABEL_CLEAR = 8
const RIM_SLACK = 8
// How strongly the links show: faint where there are many, and stronger
// where there are few, so thirty links read as well as three hundred.
const LINK_ALPHA = 0.13
const LINK_ALPHA_MAX = 0.32
const LINK_ALPHA_AT = 340

// The layout's angles are degrees clockwise from the wheel's opening, which
// stands `layout.rotation` degrees from the top. These turn them into the
// canvas's radians (clockwise from three o'clock) and points, and a point
// back into one.
const canvasRadians = (angle, layout) => ((angle + layout.rotation - 90) * Math.PI) / 180

const pointAt = (radius, angle, layout) => {
  const [cx, cy] = layout.center
  const radians = ((angle + layout.rotation) * Math.PI) / 180
  return [cx + radius * Math.sin(radians), cy - radius * Math.cos(radians)]
}

const angleAt = (x, y, layout) => {
  const [cx, cy] = layout.center
  return ((Math.atan2(x - cx, cy - y) * 180) / Math.PI - layout.rotation + 720) % 360
}

export default class extends Controller {
  static targets = ["canvas", "status", "videoButton", "videoLabel"]
  static values = { plate: Object }

  connect() {
    this.names = true
    this.credit = true
    this.shown = new Set(this.plateValue.stats.filter((stat) => stat.on).map((stat) => String(stat.key)))
    this.lit = null
    this.marks = new Map()
    this.redraw = () => this.draw()
    window.addEventListener("resize", this.redraw)
    this.themeObserver = new MutationObserver(this.redraw)
    this.themeObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] })
    this.ready = this.prepare().then(this.redraw)
  }

  disconnect() {
    window.removeEventListener("resize", this.redraw)
    this.themeObserver.disconnect()
    this.disconnected = true
  }

  get layout() {
    return this.names ? this.plateValue.named : this.plateValue.plain
  }

  // ── Actions ────────────────────────────────────────────────────────────

  toggleNames(event) {
    this.names = event.target.checked
    this.draw()
  }

  toggleCredit(event) {
    this.credit = event.target.checked
    this.draw()
  }

  toggleStat(event) {
    if (event.target.checked) this.shown.add(event.target.value)
    else this.shown.delete(event.target.value)
    this.draw()
  }

  hover(event) {
    const rect = this.canvasTarget.getBoundingClientRect()
    const x = ((event.clientX - rect.left) / rect.width) * SIZE
    const y = ((event.clientY - rect.top) / rect.height) * SIZE
    this.light(this.sliceAt(x, y))
  }

  unlight() {
    this.light(null)
  }

  key(event) {
    const count = this.layout.slices.length
    if (count === 0) return
    const step = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[event.key]
    if (event.key === "Escape") {
      this.light(null)
    } else if (step) {
      event.preventDefault()
      this.light(this.lit === null ? (step > 0 ? 0 : count - 1) : (this.lit + step + count) % count)
    }
  }

  async downloadImage() {
    await this.ready
    const canvas = document.createElement("canvas")
    canvas.width = canvas.height = SIZE * IMAGE_SCALE
    this.paint(canvas.getContext("2d"), { scale: IMAGE_SCALE })
    const blob = await new Promise((resolve) => canvas.toBlob(resolve, "image/png"))
    if (!blob) return
    this.save(blob, "png")
  }

  async downloadVideo() {
    if (this.recording) return
    this.recording = true
    this.videoButtonTarget.disabled = true
    const label = this.videoLabelTarget.textContent
    try {
      await this.ready
      const progress = (share) => {
        this.videoLabelTarget.textContent = t("library_plate.making_video", { percent: Math.round(share * 100) })
      }
      const video = "VideoEncoder" in window ? await this.encodeMp4(progress) : await this.recordWebm(progress)
      if (video && !this.disconnected) {
        this.save(video.blob, video.extension)
      }
    } catch (error) {
      console.error(error)
      this.statusTarget.textContent = t("library_plate.video_failed")
      this.videoLabelTarget.textContent = t("library_plate.video_failed")
      await new Promise((resolve) => setTimeout(resolve, 4000))
    } finally {
      this.videoLabelTarget.textContent = label
      this.videoButtonTarget.disabled = false
      this.recording = false
    }
  }

  // ── Downloads ──────────────────────────────────────────────────────────

  save(blob, extension) {
    const url = URL.createObjectURL(blob)
    const link = document.createElement("a")
    link.href = url
    link.download = `${this.plateValue.file_name}-${this.plateValue.number}.${extension}`
    document.body.append(link)
    link.click()
    link.remove()
    setTimeout(() => URL.revokeObjectURL(url), 1000)
  }

  // Every frame drawn and handed to the browser's H.264 encoder, written into
  // an MP4 as it comes out: faster than real time, and the same file on every
  // browser that has WebCodecs.
  async encodeMp4(progress) {
    const { Muxer, ArrayBufferTarget } = await import("mp4-muxer")
    const config = await this.encoderConfig()
    if (!config) return this.recordWebm(progress)

    const muxer = new Muxer({
      target: new ArrayBufferTarget(),
      video: { codec: "avc", width: SIZE, height: SIZE, frameRate: FPS },
      fastStart: "in-memory"
    })
    let failure = null
    const encoder = new VideoEncoder({
      output: (chunk, meta) => muxer.addVideoChunk(chunk, meta),
      error: (error) => { failure = error }
    })
    encoder.configure(config)

    const canvas = document.createElement("canvas")
    canvas.width = canvas.height = SIZE
    const context = canvas.getContext("2d")
    const theme = this.theme()
    const frames = Math.round(this.loopLength() * FPS)
    for (let index = 0; index < frames; index++) {
      if (this.disconnected || failure) break
      this.paint(context, { time: index / FPS, theme })
      const frame = new VideoFrame(canvas, { timestamp: Math.round((index * 1e6) / FPS), duration: Math.round(1e6 / FPS) })
      encoder.encode(frame, { keyFrame: index % (FPS * 2) === 0 })
      frame.close()
      if (index % 10 === 0) {
        progress(index / frames)
        await new Promise((resolve) => setTimeout(resolve, 0))
      }
      while (encoder.encodeQueueSize > ENCODE_QUEUE && !this.disconnected && !failure) {
        await new Promise((resolve) => setTimeout(resolve, 5))
      }
    }
    await encoder.flush()
    encoder.close()
    if (failure) throw failure
    if (this.disconnected) return null

    muxer.finalize()
    return { blob: new Blob([muxer.target.buffer], { type: "video/mp4" }), extension: "mp4" }
  }

  // H.264 at a level that takes a 1080 square at 30 frames, high profile
  // first; nil where the browser has neither.
  async encoderConfig() {
    for (const codec of ["avc1.640028", "avc1.4d0028", "avc1.42002a"]) {
      const config = { codec, width: SIZE, height: SIZE, bitrate: 8_000_000, framerate: FPS, avc: { format: "avc" } }
      const { supported } = await VideoEncoder.isConfigSupported(config).catch(() => ({ supported: false }))
      if (supported) return config
    }
    return null
  }

  // Where there is no encoder: the loop played once on a canvas and recorded
  // as it plays, so it takes as long as the loop.
  async recordWebm(progress) {
    if (!("MediaRecorder" in window)) throw new Error("No way to record a video here")

    const canvas = document.createElement("canvas")
    canvas.width = canvas.height = SIZE
    const context = canvas.getContext("2d")
    const theme = this.theme()
    this.paint(context, { time: 0, theme })
    const type = ["video/webm;codecs=vp9", "video/webm", "video/mp4"].find((each) => MediaRecorder.isTypeSupported(each))
    if (!type) throw new Error("No recordable video type here")

    const recorder = new MediaRecorder(canvas.captureStream(FPS), { mimeType: type, videoBitsPerSecond: 8_000_000 })
    const chunks = []
    recorder.ondataavailable = (event) => event.data.size && chunks.push(event.data)
    const stopped = new Promise((resolve) => { recorder.onstop = resolve })
    const length = this.loopLength()
    recorder.start()
    const start = performance.now()
    await new Promise((resolve) => {
      const frame = (now) => {
        const time = (now - start) / 1000
        if (time >= length || this.disconnected) return resolve()
        this.paint(context, { time, theme })
        progress(time / length)
        requestAnimationFrame(frame)
      }
      requestAnimationFrame(frame)
    })
    recorder.stop()
    await stopped
    if (this.disconnected) return null

    const mime = type.split(";")[0]
    return { blob: new Blob(chunks, { type: mime }), extension: mime === "video/mp4" ? "mp4" : "webm" }
  }

  // ── Lighting ───────────────────────────────────────────────────────────

  light(index) {
    if (index === this.lit) return
    this.lit = index
    this.draw()
    const slice = index === null ? null : this.layout.slices[index]
    this.statusTarget.textContent = slice ? t("library_plate.lit", { name: slice.name, count: slice.count }) : ""
  }

  // The slice under a point on the plate: within the wheel, or its name
  // beyond the rim.
  sliceAt(x, y) {
    const layout = this.layout
    const [cx, cy] = layout.center
    const radius = Math.hypot(x - cx, y - cy)
    const reach = layout.outer + (this.names ? 170 : 10)
    if (radius < layout.inner * 0.6 || radius > reach) return null

    const angle = angleAt(x, y, layout)
    const slice = layout.slices.find((each) => angle >= each.start && angle <= each.finish)
    return slice ? slice.index : null
  }

  // ── Drawing ────────────────────────────────────────────────────────────

  async prepare() {
    const fonts = this.fonts()
    await Promise.all([
      document.fonts.load(`400 48px ${fonts.serif}`),
      document.fonts.load(`500 18px ${fonts.sans}`),
      document.fonts.load(`400 16px ${fonts.mono}`)
    ]).catch(() => {})
    this.mark = new Image()
    this.mark.src = this.plateValue.mark
    await this.mark.decode().catch(() => { this.mark = null })
  }

  fonts() {
    const style = getComputedStyle(document.documentElement)
    const read = (name, fallback) => style.getPropertyValue(name).trim() || fallback
    return { serif: read("--font-serif", "serif"), sans: read("--font-sans", "sans-serif"), mono: read("--font-mono", "monospace") }
  }

  // The theme's inks, as the page resolves them now.
  theme() {
    const probe = document.createElement("span")
    probe.style.display = "none"
    this.element.append(probe)
    const color = (token) => {
      probe.style.color = `var(--${token})`
      return getComputedStyle(probe).color
    }
    const theme = {
      dark: document.documentElement.classList.contains("dark"),
      paper: color("background"),
      ink: color("foreground"),
      muted: color("muted-foreground"),
      rule: color("border"),
      cartouche: color("primary"),
      cartoucheInk: color("primary-foreground"),
      fonts: this.fonts()
    }
    probe.remove()
    return theme
  }

  // The page's still, at the screen's density.
  draw() {
    if (!this.hasCanvasTarget) return
    const canvas = this.canvasTarget
    const scale = Math.min(IMAGE_SCALE, (canvas.clientWidth * (window.devicePixelRatio || 1)) / SIZE) || 1
    const pixels = Math.round(SIZE * scale)
    if (canvas.width !== pixels) canvas.width = canvas.height = pixels
    this.paint(canvas.getContext("2d"), { scale, lit: this.lit })
  }

  // The plate, whole: at `time` a frame of the loop, else the still, with
  // slice `lit` lit.
  paint(context, { scale = 1, time = null, lit = null, theme = this.theme() } = {}) {
    const layout = this.layout
    const frame = time === null ? { grow: Infinity, links: 1, lit, glow: lit === null ? 0 : 1, figure: 1 } : this.frameAt(time, layout)

    context.setTransform(scale, 0, 0, scale, 0, 0)
    context.globalAlpha = 1
    context.fillStyle = theme.paper
    context.fillRect(0, 0, SIZE, SIZE)
    context.strokeStyle = theme.rule
    context.lineWidth = 1
    context.strokeRect(RULE_INSET, RULE_INSET, SIZE - RULE_INSET * 2, SIZE - RULE_INSET * 2)

    this.clearing = this.clearingFor(context, layout, theme)
    this.obstacles = [
      this.paintHeading(context, theme),
      this.paintKey(context, theme),
      this.paintStats(context, theme),
      this.credit ? this.paintCredit(context, theme) : null
    ].filter(Boolean)
    context.save()
    this.paintWheel(context, layout, theme, frame)
    context.restore()
  }

  // Where the loop is at `time`: how far the rings have grown (a radius),
  // how much of each link is drawn, which slice is lit and how brightly, and
  // how much of the figure shows.
  frameAt(time, layout) {
    const rings = layout.rings
    let grow = layout.inner
    if (rings.length) {
      const slot = GROW / rings.length
      const index = Math.min(rings.length - 1, Math.floor(time / slot))
      const share = Math.min(1, Math.max(0, (time - index * slot) / slot))
      grow = time >= GROW ? Infinity : rings[index].inner + (rings[index].outer - rings[index].inner) * share
    }
    const links = Math.min(1, Math.max(0, (time - (GROW - LINKS_IN)) / LINKS_IN))
    const { each, count } = this.lighting(layout)
    let lit = null
    let glow = 0
    const lighting = time - GROW
    if (lighting >= 0 && lighting < each * count) {
      lit = Math.floor(lighting / each)
      const into = lighting - lit * each
      glow = Math.min(1, into / LIGHT_EDGE, (each - into) / LIGHT_EDGE)
    }
    const fadeStart = this.loopLength() - FADE
    const figure = time < fadeStart ? 1 : Math.max(0, 1 - (time - fadeStart) / FADE)
    return { grow, links, lit, glow, figure }
  }

  // How long each slice is lit, and how many are: every one, for less each
  // past LIGHTING seconds, down to LIGHT_MIN, then only as many as fit.
  lighting(layout) {
    const slices = layout.slices.length
    const each = Math.max(LIGHT_MIN, Math.min(LIGHT, LIGHTING / Math.max(slices, 1)))
    return { each, count: Math.min(slices, Math.floor(LIGHTING / each) || slices) }
  }

  loopLength() {
    const { each, count } = this.lighting(this.layout)
    return GROW + each * count + FADE
  }

  // The wheel, every part of it faded by how much of the figure shows
  // (frame.figure).
  paintWheel(context, layout, theme, frame) {
    const alpha = (value) => { context.globalAlpha = value * frame.figure }
    const [cx, cy] = layout.center
    const colors = layout.slices.map((slice) => (theme.dark ? slice.dark : slice.light))
    const toRadians = (angle) => canvasRadians(angle, layout)
    const outer = Math.min(frame.grow, layout.outer)

    // Each slice a faint wash of its color, as far as the rings have grown,
    // fading in from its edges, so a folder reads as a place and not only a
    // scatter of dots, and no hard seam runs between two.
    layout.slices.forEach((slice, index) => {
      if (outer <= layout.inner) return
      alpha(1)
      const span = this.washSpan(layout, slice)
      context.fillStyle = this.wash(context, layout, span, colors[index], WASH * this.dim(frame, index, 1, 0.4, 2))
      context.beginPath()
      context.arc(cx, cy, outer, toRadians(span.from), toRadians(span.to))
      context.arc(cx, cy, layout.inner, toRadians(span.to), toRadians(span.from), true)
      context.closePath()
      context.fill()
    })

    // The years: a hairline arc at each ring's edge, open at the opening,
    // where the scale stands along its middle.
    const open = [toRadians(layout.opening / 2), toRadians(360 - layout.opening / 2)]
    context.strokeStyle = theme.muted
    context.lineWidth = 0.7
    alpha(0.38)
    if (frame.grow > layout.inner) {
      context.beginPath()
      context.arc(cx, cy, layout.inner, ...open)
      context.stroke()
    }
    context.font = `500 ${YEAR_SIZE}px ${theme.fonts.mono}`
    context.textAlign = "center"
    context.textBaseline = "middle"
    layout.rings.forEach((ring) => {
      if (ring.inner >= frame.grow) return
      const edge = Math.min(ring.outer, frame.grow)
      alpha(0.38)
      context.beginPath()
      context.arc(cx, cy, edge, ...open)
      context.stroke()
      if (ring.labeled && edge === ring.outer) {
        alpha(1)
        context.fillStyle = theme.muted
        context.fillText(String(ring.year), ...pointAt((ring.inner + ring.outer) / 2, 0, layout))
      }
    })

    // The links, bundled through the middle, in faint ink, and a lit
    // slice's in its color.
    if (frame.links > 0) {
      const faint = Math.min(LINK_ALPHA_MAX, LINK_ALPHA * Math.sqrt(LINK_ALPHA_AT / Math.max(layout.links.length, 1)))
      const lit = []
      context.lineWidth = 0.9
      context.strokeStyle = theme.ink
      layout.links.forEach((link) => {
        const [from, to] = link.slice(8)
        if (frame.lit !== null && frame.glow > 0 && (from === frame.lit || to === frame.lit)) lit.push(link)
        alpha(faint * (frame.lit === null ? 1 : 1 - 0.5 * frame.glow))
        this.curve(context, link.slice(0, 8), frame.links)
      })
      context.lineWidth = 1.4
      context.strokeStyle = colors[frame.lit]
      alpha(0.9 * frame.glow)
      lit.forEach((link) => this.curve(context, link.slice(0, 8), frame.links))
    }

    // The files: a solid dot, or a ring for an attachment, each in its
    // slice's color, showing once the rings have grown past it.
    layout.dots.forEach(([x, y, r, slice, , attachment]) => {
      if (Math.hypot(x - cx, y - cy) > frame.grow) return
      alpha(this.dim(frame, slice, 1, 0.28, 1))
      context.beginPath()
      context.arc(x, y, r, 0, Math.PI * 2)
      if (attachment) {
        context.fillStyle = theme.paper
        context.fill()
        context.strokeStyle = colors[slice]
        context.lineWidth = Math.max(1, r * 0.22)
        context.stroke()
      } else {
        context.fillStyle = colors[slice]
        context.fill()
      }
    })

    // The root folders' names at the rim, when the person turned them on.
    alpha(1)
    context.font = `500 ${LABEL_SIZE}px ${theme.fonts.sans}`
    layout.slices.forEach((slice, index) => {
      if (!slice.label || outer < layout.outer) return
      context.save()
      alpha(this.dim(frame, index, 1, 0.28, 1))
      context.fillStyle = frame.lit === index && frame.glow > 0 ? colors[index] : theme.ink
      this.paintName(context, layout, slice)
      context.restore()
    })
    alpha(1)
  }

  // A slice's name: set along the rim, centered on the slice, where it fits
  // the slice's arc, upright on either half; else set outward from the rim
  // and cut short of the corners' words.
  paintName(context, layout, slice) {
    const text = slice.label.text
    if (!this.fitsAlongRim(context, layout, slice)) {
      const label = slice.label
      context.textBaseline = "middle"
      context.translate(label.x, label.y)
      context.rotate((label.rotate * Math.PI) / 180)
      context.textAlign = label.anchor === "end" ? "right" : "left"
      context.fillText(this.fit(context, text, this.labelRoom(label)), 0, 0)
      return
    }

    const radius = layout.outer + LABEL_GAP
    const width = context.measureText(text).width
    const middle = (slice.start + slice.finish) / 2
    const onPlate = (((middle + layout.rotation) % 360) + 360) % 360
    const bottom = onPlate > 90 && onPlate < 270
    context.textAlign = "center"
    context.textBaseline = bottom ? "top" : "alphabetic"
    let along = 0
    for (const character of text) {
      const advance = context.measureText(character).width
      const offset = ((along + advance / 2 - width / 2) / radius) * (180 / Math.PI)
      const angle = bottom ? middle - offset : middle + offset
      context.save()
      context.translate(...pointAt(radius, angle, layout))
      context.rotate(((angle + layout.rotation) * Math.PI) / 180 + (bottom ? Math.PI : 0))
      context.fillText(character, 0, 0)
      context.restore()
      along += advance
    }
  }

  // Whether a slice's name fits along the rim, in the type it is drawn in.
  fitsAlongRim(context, layout, slice) {
    const sweep = ((slice.finish - slice.start) * Math.PI) / 180
    return context.measureText(slice.label.text).width <= sweep * (layout.outer + LABEL_GAP) - RIM_SLACK
  }

  // How long an outward name may run before it comes within LABEL_CLEAR of
  // the words in a corner or the card's margin.
  labelRoom(label) {
    const radians = (label.rotate * Math.PI) / 180
    const direction = label.anchor === "end" ? -1 : 1
    const dx = Math.cos(radians) * direction
    const dy = Math.sin(radians) * direction
    const half = LABEL_SIZE / 2 + LABEL_CLEAR
    const blocked = (x, y) => x < MARGIN || x > RIGHT || y < MARGIN || y > BOTTOM ||
      (this.obstacles || []).some((box) => x > box.left - half && x < box.right + half && y > box.top - half && y < box.bottom + half)
    let room = 0
    while (room < SIZE && !blocked(label.x + dx * (room + 2), label.y + dy * (room + 2))) room += 2
    return room
  }

  // What the corners keep out of: the wheel, and the band of names beyond
  // it only where a name stands, as the span of angles each name takes. A
  // name set outward counts only where it starts, since it is cut short of
  // the corners' words anyway.
  clearingFor(context, layout, theme) {
    const spans = []
    if (this.names) {
      context.font = `500 ${LABEL_SIZE}px ${theme.fonts.sans}`
      const radius = layout.outer + LABEL_GAP
      layout.slices.forEach((slice) => {
        if (!slice.label) return
        const half = this.fitsAlongRim(context, layout, slice) ? context.measureText(slice.label.text).width / 2 : LABEL_SIZE
        const reach = ((half + CORNER_CLEAR) / radius) * (180 / Math.PI)
        const middle = (slice.start + slice.finish) / 2
        spans.push([middle - reach, middle + reach])
      })
    }
    return {
      layout,
      wheel: layout.outer + CORNER_CLEAR,
      band: layout.outer + LABEL_GAP + LABEL_BAND + CORNER_CLEAR,
      spans
    }
  }

  // Whether a point is inside the clearing.
  cleared(x, y) {
    const { layout, wheel, band, spans } = this.clearing
    const [cx, cy] = layout.center
    const radius = Math.hypot(x - cx, y - cy)
    if (radius <= wheel) return true
    if (radius > band) return false
    const angle = angleAt(x, y, layout)
    return spans.some(([from, to]) => angle >= from && angle <= to)
  }

  // How far a corner's line at height `y` may run from its edge (the left
  // margin, or the right) before it meets the clearing.
  cornerRoom(y, fromRight = false) {
    const full = RIGHT - MARGIN
    for (let room = 0; room < full; room += 2) {
      const x = fromRight ? RIGHT - room : MARGIN + room
      if (this.cleared(x, y)) return Math.max(0, room - 2)
    }
    return full
  }

  // Where a slice's wash runs, in degrees: past each edge by half the gap to
  // its neighbor and half the fade, so the fades of two neighbors meet in
  // the middle of the gap and cross there. Flat, with no fade, where the
  // browser has no conic gradient.
  washSpan(layout, slice) {
    if (!("createConicGradient" in CanvasRenderingContext2D.prototype)) return { from: slice.start, to: slice.finish, feather: 0 }
    const [first, second] = layout.slices
    const gap = second ? second.start - first.finish : 0
    const feather = Math.min(WASH_FEATHER, (slice.finish - slice.start) * 0.6)
    const reach = gap / 2 + feather / 2
    return { from: slice.start - reach, to: slice.finish + reach, feather }
  }

  // A slice's wash over its span: its color at `strength`, fading in and out
  // over the span's feather at each end.
  wash(context, layout, { from, to, feather }, color, strength) {
    const tint = (alpha) => {
      const [r, g, b] = [1, 3, 5].map((at) => parseInt(color.slice(at, at + 2), 16))
      return `rgba(${r}, ${g}, ${b}, ${alpha})`
    }
    if (!feather) return tint(strength)
    const sweep = to - from
    const [cx, cy] = layout.center
    const gradient = context.createConicGradient(canvasRadians(from, layout), cx, cy)
    gradient.addColorStop(0, tint(0))
    gradient.addColorStop(feather / 360, tint(strength))
    gradient.addColorStop((sweep - feather) / 360, tint(strength))
    gradient.addColorStop(sweep / 360, tint(0))
    gradient.addColorStop(1, tint(0))
    return gradient
  }

  // How strongly slice `index` shows: `base` with nothing lit, `dimmed` when
  // another is lit fully, `lit` when it is.
  dim(frame, index, base, dimmed, lit) {
    if (frame.lit === null || frame.glow === 0) return base
    const target = frame.lit === index ? lit : dimmed
    return base + (target - base) * frame.glow
  }

  // A cubic curve drawn `share` of the way along.
  curve(context, [x0, y0, x1, y1, x2, y2, x3, y3], share) {
    if (share < 1) {
      const lerp = (a, b) => a + (b - a) * share
      const ax = lerp(x0, x1), ay = lerp(y0, y1), bx = lerp(x1, x2), by = lerp(y1, y2), cx = lerp(x2, x3), cy = lerp(y2, y3)
      const dx = lerp(ax, bx), dy = lerp(ay, by), ex = lerp(bx, cx), ey = lerp(by, cy)
      ;[x1, y1, x2, y2, x3, y3] = [ax, ay, dx, dy, lerp(dx, ex), lerp(dy, ey)]
    }
    context.beginPath()
    context.moveTo(x0, y0)
    context.bezierCurveTo(x1, y1, x2, y2, x3, y3)
    context.stroke()
  }

  // The top left corner: the cartouche, the library's name and the date it
  // shows the library as of, the name shrinking to keep clear of the wheel
  // however long it is. Answers the box it takes.
  paintHeading(context, theme) {
    context.textAlign = "left"
    context.textBaseline = "alphabetic"
    context.font = `500 ${CARTOUCHE_SIZE}px ${theme.fonts.sans}`
    if ("letterSpacing" in context) context.letterSpacing = "1px"
    const plate = t("library_plate.plate", { number: this.plateValue.number }).toUpperCase()
    const width = context.measureText(plate).width + 20
    context.fillStyle = theme.cartouche
    context.fillRect(MARGIN, MARGIN, width, 31)
    context.fillStyle = theme.cartoucheInk
    context.fillText(plate, MARGIN + 10, MARGIN + 21.5)
    if ("letterSpacing" in context) context.letterSpacing = "0px"

    const name = this.plateValue.library
    let size = TITLE_MAX
    let baseline, room
    for (; ; size--) {
      context.font = `400 ${size}px ${theme.fonts.serif}`
      baseline = MARGIN + 40 + size * 0.8
      room = this.cornerRoom(baseline + size * 0.22)
      if (context.measureText(name).width <= room || size <= TITLE_MIN) break
    }
    context.fillStyle = theme.ink
    const title = this.fit(context, name, room)
    context.fillText(title, MARGIN, baseline)
    let right = MARGIN + context.measureText(title).width
    const dateBaseline = baseline + DATE_SIZE + 16
    context.font = `400 ${DATE_SIZE}px ${theme.fonts.mono}`
    context.fillStyle = theme.muted
    const date = this.fit(context, this.plateValue.as_of, this.cornerRoom(dateBaseline + 4))
    context.fillText(date, MARGIN, dateBaseline)
    right = Math.max(right, MARGIN + width, MARGIN + context.measureText(date).width)
    return { left: 0, right, top: 0, bottom: dateBaseline + 6 }
  }

  // The bottom right corner, over the credit: what the wheel's marks mean,
  // in ink, a line each, set right with its mark at the edge: a curve, a
  // ring, and dots growing with their weight. The slices are named and the
  // rings carry their years, so this says the rest. Answers the box it
  // takes.
  paintKey(context, theme) {
    const marks = 44
    const edge = RIGHT - marks
    const items = [
      { text: t("library_plate.links"), draw: (y) => {
        context.strokeStyle = theme.ink
        context.lineWidth = 1.4
        context.beginPath()
        context.moveTo(edge + 14, y + 6)
        context.bezierCurveTo(edge + 22, y - 9, edge + 34, y - 9, edge + 42, y + 6)
        context.stroke()
      } },
      { text: t("library_plate.attachments"), draw: (y) => this.dot(context, edge + 36, y, 6.5, theme, true) },
      { text: t("library_plate.files"), draw: (y) => {
        this.dot(context, edge + 8, y, 3.5, theme, false)
        this.dot(context, edge + 21, y, 5.5, theme, false)
        this.dot(context, edge + 36, y, 8, theme, false)
      } }
    ]
    context.font = `400 ${KEY_SIZE}px ${theme.fonts.sans}`
    context.textBaseline = "alphabetic"
    context.textAlign = "right"
    const width = marks + 10 + Math.max(...items.map((item) => context.measureText(item.text).width))
    const top = BOTTOM - (this.credit ? KEY_OVER_CREDIT : 0) - 7 - (items.length - 1) * KEY_LINE
    items.forEach((item, index) => {
      const y = top + index * KEY_LINE
      item.draw(y)
      context.fillStyle = theme.ink
      context.fillText(item.text, edge - 10, y + 7)
    })
    return { left: RIGHT - width, right: SIZE, top: top - 14, bottom: SIZE }
  }

  // One of the key's marks: a dot, or a ring for an attachment.
  dot(context, x, y, r, theme, hollow) {
    context.beginPath()
    context.arc(x, y, r, 0, Math.PI * 2)
    if (hollow) {
      context.strokeStyle = theme.ink
      context.lineWidth = 1.6
      context.stroke()
    } else {
      context.fillStyle = theme.ink
      context.fill()
    }
  }

  // The bottom left corner: the stats the person picked, a line each, each
  // number before its word, as large as the corner holds them: smaller past
  // three, and smaller again until every line clears the wheel. Answers the
  // box it takes.
  paintStats(context, theme) {
    const stats = this.plateValue.stats.filter((stat) => this.shown.has(String(stat.key)))
    if (stats.length === 0) return null
    context.textAlign = "left"
    context.textBaseline = "alphabetic"
    const measure = (scale) => {
      const [size, labelSize, line] = [STAT_SIZE, STAT_LABEL_SIZE, STAT_LINE].map((each) => Math.round(each * scale))
      const rows = stats.map(({ value, label }, index) => {
        const y = BOTTOM - (stats.length - 1 - index) * line
        context.font = `400 ${size}px ${theme.fonts.serif}`
        const number = context.measureText(String(value)).width
        context.font = `400 ${labelSize}px ${theme.fonts.sans}`
        const width = number + 10 + context.measureText(label).width
        return { value, label, y, number, width, fits: width <= this.cornerRoom(y - size * 0.75) }
      })
      return { size, labelSize, line, rows }
    }
    let scale = Math.min(1, (3 / stats.length) ** 0.6)
    let layout = measure(scale)
    while (scale > 0.5 && !layout.rows.every((row) => row.fits)) layout = measure((scale *= 0.95))

    const { size, labelSize, line, rows } = layout
    let right = MARGIN
    rows.forEach(({ value, label, y, number }) => {
      context.font = `400 ${size}px ${theme.fonts.serif}`
      context.fillStyle = theme.ink
      context.fillText(String(value), MARGIN, y)
      context.font = `400 ${labelSize}px ${theme.fonts.sans}`
      const word = this.fit(context, label, this.cornerRoom(y - size * 0.75) - number - 10)
      context.fillText(word, MARGIN + number + 10, y)
      right = Math.max(right, MARGIN + number + 10 + context.measureText(word).width)
    })
    return { left: 0, right, top: BOTTOM - (rows.length - 1) * line - size * 0.75, bottom: SIZE }
  }

  // The credit, under the key on the stats' last line, set right under a
  // hairline (CREDIT_RULE) so it reads as the plate's signature and not a
  // line of the key: "Made with", the mark and the name. Answers the box it
  // takes.
  paintCredit(context, theme) {
    const y = BOTTOM
    const madeWith = t("library_plate.made_with")
    context.save()
    context.textBaseline = "alphabetic"
    context.textAlign = "right"
    context.font = `400 ${BRAND_SIZE}px ${theme.fonts.serif}`
    context.fillStyle = theme.ink
    const brand = this.plateValue.brand
    context.fillText(brand, RIGHT, y)
    let x = RIGHT - context.measureText(brand).width - 7
    const mark = this.inkedMark(theme.ink)
    if (mark) {
      context.drawImage(mark, x - MARK_SIZE, y - MARK_SIZE * 0.85, MARK_SIZE, MARK_SIZE)
      x -= MARK_SIZE + 10
    }
    context.font = `400 ${KEY_SIZE}px ${theme.fonts.sans}`
    context.fillText(madeWith, x, y)
    const left = x - context.measureText(madeWith).width
    context.strokeStyle = theme.muted
    context.globalAlpha = 0.5
    context.lineWidth = 1
    context.beginPath()
    context.moveTo(left, Math.round(y - CREDIT_RULE) + 0.5)
    context.lineTo(RIGHT, Math.round(y - CREDIT_RULE) + 0.5)
    context.stroke()
    context.restore()
    return { left, right: SIZE, top: y - CREDIT_RULE - 4, bottom: SIZE }
  }

  // The mark in `color`, drawn once per color.
  inkedMark(color) {
    if (!this.mark) return null
    if (!this.marks.has(color)) {
      const canvas = document.createElement("canvas")
      canvas.width = canvas.height = 88
      const context = canvas.getContext("2d")
      context.drawImage(this.mark, 0, 0, 88, 88)
      context.globalCompositeOperation = "source-in"
      context.fillStyle = color
      context.fillRect(0, 0, 88, 88)
      this.marks.set(color, canvas)
    }
    return this.marks.get(color)
  }

  // `text` cut to `width` with an ellipsis.
  fit(context, text, width) {
    if (context.measureText(text).width <= width) return text
    let cut = text
    while (cut.length > 1 && context.measureText(`${cut}…`).width > width) cut = cut.slice(0, -1)
    return `${cut.trimEnd()}…`
  }
}
