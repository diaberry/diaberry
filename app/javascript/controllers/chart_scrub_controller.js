import { Controller } from "@hotwired/stimulus"
import { clock } from "controllers/clock"

// Reading a day. On a wide screen each chart answers the pointer on its own —
// a crosshair inside its own plot and a card above it, which is what the
// design does. Under 860px a drag across all four fills the sticky bar
// instead, the one real behaviour switch on this screen (SPEC §8.3).
//
// Every number shown was rendered into the page by the server. This never
// fetches anything.
//
// The plot is as long as the day was (SPEC §4.4, §8.3): 1440 minutes on an
// ordinary one, 1380 or 1500 when the clocks change, anything around a
// flight. Minutes here are elapsed ones, from the day's first moment, and
// the time a card writes is read off the day's segments: what the clock on
// the wall said, with the date after it when that was not this one.
const WIDTH = 1000
const GUTTER = 46
const PLOT = WIDTH - GUTTER
const MINUTES = 1440
const BAR_LAYOUT_MAX = 860
const BOLUS_WINDOW_MIN = 15
// The design gives up on a dose more than 26 viewBox units from the pointer.
const BOLUS_REACH = 26
const VERY_LOW_MGDL = 54
const VERY_HIGH_MGDL = 250
// Past this much of the way across the plot the adjustment card would run off
// the right edge, so it opens leftwards instead.
const ADJUST_TIP_FLIP_PCT = 72
// The jump card hangs centred under its badge, except near either edge, where
// it opens away from it (the design's tzJumpShift).
const JUMP_TIP_EDGE_PCT = 12
const ADJUST_TIP_GAP = 7

export default class extends Controller {
  static targets = [
    "stack", "guide", "bar", "hint", "time", "glucose", "bolusReadout", "basalReadout",
    "iobReadout", "cobReadout", "adjustReadout"
  ]
  static values = {
    readings: { type: Array, default: [] },
    boluses: { type: Array, default: [] },
    basals: { type: Array, default: [] },
    // [minute, units on board, grams on board] on a fixed grid.
    onboard: { type: Array, default: [] },
    carbs: { type: Boolean, default: false },
    unit: String,
    mmol: { type: Boolean, default: true },
    low: Number,
    high: Number,
    // [start minute, end minute, name] per adjustment, for the phone's slot.
    adjustments: { type: Array, default: [] },
    // Where today stops. The plot is a whole day wide, so on today the right of
    // it is a future with nothing in it to read (SPEC §8.3).
    cut: { type: Number, default: MINUTES },
    // { length, segments: [[elapsed, wall]], dates: { "-1": "1 Jan", … } }:
    // how long the day was, what the clock read from each elapsed minute on,
    // and the other dates it might have read (SPEC §8.3).
    day: { type: Object, default: {} },
    // "12h" or "24h", the account's clock (SPEC §4.9).
    clock: { type: String, default: "12h" }
  }

  // ---- one chart at a time, on a wide screen ----------------------------

  hover(event) {
    const block = event.currentTarget
    if (this.compact) return this.hide(block)
    // The pill wins. While one is hovered the glucose crosshair and readout
    // stay out of the way, because the card explaining the pill is the answer
    // the pointer asked for (Timeline.md §4).
    if (this.adjustHovered || this.jumpHovered) return this.hide(block)

    const minute = this.minuteAt(event, block)
    if (minute === null) return this.hide(block)

    const readout = this.readout(block.dataset.chart, minute)
    if (!readout) return this.hide(block)

    this.draw(block, readout)
  }

  leave(event) {
    this.hide(event.currentTarget)
  }

  readout(chart, minute) {
    if (chart === "glucose") return this.glucoseReadout(minute)
    if (chart === "bolus") return this.bolusReadout(minute)
    if (chart === "basal") return this.basalReadout(minute)
    if (chart === "onboard") return this.onboardReadout(minute)
    return null
  }

  glucoseReadout(minute) {
    const reading = this.nearestReading(minute)
    if (!reading) return null
    const [at, mgdl] = reading
    return { minute: at, time: this.time(at), value: `${this.format(mgdl)} ${this.unitValue}`,
             tone: this.tone(mgdl) }
  }

  // The dose nearest the pointer, not a window's total: the tooltip points at
  // one bar, and gives up if the nearest is too far to be what you meant.
  bolusReadout(minute) {
    let best = null
    let distance = Infinity
    for (const sample of this.bolusesValue) {
      const gap = Math.abs(this.plotX(sample[0]) - this.plotX(minute))
      if (gap < distance) {
        distance = gap
        best = sample
      }
    }
    if (!best || distance > BOLUS_REACH) return null
    return { minute: best[0], time: this.time(best[0]),
             value: `${best[1].toFixed(2)} U`, tone: "bolus" }
  }

  // Value first, then the stretch it covers — the design reads the rate as
  // the headline and the span as the detail.
  basalReadout(minute) {
    const segment = this.basalsValue.find(
      (sample) => minute >= sample[0] && minute < sample[0] + sample[1]
    )
    if (!segment) return null
    const [start, length, rate] = segment
    const span = `${clock(this.wall(start), this.clockValue)} to ${clock(this.wall(start + length), this.clockValue)}`
    return { minute: minute, time: span,
             value: `${rate.toFixed(2)} U/hr`, tone: "basal" }
  }

  // Unlike the other three this one is a continuous curve, so the card follows
  // the pointer rather than snapping to the nearest sample: the value is read
  // between the two samples the pointer sits between. Where the loop said
  // nothing there is no card at all.
  onboardReadout(minute) {
    const at = this.onBoardAt(minute)
    if (!at) return null

    const readout = { minute: minute, time: this.time(minute),
                      value: `${this.units(at.iob)} U`, tone: "iob" }
    if (this.carbsValue) readout.second = at.cob === null ? "—" : `${Math.round(at.cob)} g`
    return readout
  }

  // A grid point the loop was silent at holds a null, so the two neighbours
  // are not always both there. With one of them missing the other still
  // answers, but only while the pointer is within half a step of it — past
  // that the honest answer is nothing, and the card hides.
  onBoardAt(minute) {
    const series = this.onboardValue
    if (!series.length) return null
    if (series.length === 1) return series[0][1] === null ? null : this.point(series[0])

    const step = series[1][0] - series[0][0]
    const first = series[0][0]
    const last = series[series.length - 1][0]
    const at = Math.min(last, Math.max(first, minute))
    const index = Math.min(series.length - 2, Math.max(0, Math.floor((at - first) / step)))

    const [t0, iob0, cob0] = series[index]
    const [t1, iob1, cob1] = series[index + 1]

    if (iob0 === null && iob1 === null) return null
    if (iob0 === null) return at >= t1 - step / 2 ? this.point(series[index + 1]) : null
    if (iob1 === null) return at <= t0 + step / 2 ? this.point(series[index]) : null

    const span = t1 - t0
    const fraction = span > 0 ? (at - t0) / span : 0
    // COB can be missing where IOB is not — a loop that reports insulin and
    // says nothing about carbs. Interpolating from a null would read as zero.
    const cob = cob0 === null || cob1 === null ? null : cob0 + (cob1 - cob0) * fraction

    return { iob: iob0 + (iob1 - iob0) * fraction, cob: cob }
  }

  point(sample) {
    return { iob: sample[1], cob: sample[2] ?? null }
  }

  draw(block, readout) {
    const crosshair = block.querySelector("[data-chart-crosshair]")
    const tip = block.querySelector("[data-chart-tip]")
    const plot = block.querySelector("svg.chart")
    const x = this.plotX(readout.minute)

    // An SVG element does not implement the hidden property — assigning to it
    // just sets a stray JS field and leaves the attribute, and [hidden] in CSS
    // keeps the line invisible. The attribute is the thing to move.
    crosshair.removeAttribute("hidden")
    crosshair.setAttribute("x1", x)
    crosshair.setAttribute("x2", x)

    tip.hidden = false
    tip.style.left = `${(x / WIDTH) * 100}%`
    // Anchored to the plot, not to the block: the block also holds the heading,
    // and on the glucose chart the hour labels. The card meets the top of its
    // own line, the same on all three charts — hugging the bar it names left the
    // bolus card floating clear of the line.
    tip.style.top = `${this.plotTop(block, plot)}px`
    tip.querySelector("[data-chart-tip-time]").textContent = readout.time
    const value = tip.querySelector("[data-chart-tip-value]")
    value.textContent = readout.value
    value.dataset.tone = readout.tone

    // Only the on-board card has a second line, and only when carbs are on.
    const second = tip.querySelector("[data-chart-tip-second]")
    if (second) second.textContent = readout.second ?? "—"
  }

  hide(block) {
    block.querySelector("[data-chart-crosshair]").setAttribute("hidden", "")
    block.querySelector("[data-chart-tip]").hidden = true
  }

  plotX(minute) {
    return this.length ? GUTTER + (minute / this.length) * PLOT : GUTTER
  }

  plotTop(block, plot) {
    return plot.getBoundingClientRect().top - block.getBoundingClientRect().top
  }

  minuteAt(event, block) {
    const box = block.querySelector("svg.chart").getBoundingClientRect()
    // The pointer only drives the readout while it is inside the plot. Below
    // the plot's bottom edge — the pill lane, the hour labels — there is
    // nothing to read, and before this rule mousing along the pills kept
    // scrubbing glucose behind the card (Timeline.md §4).
    if (event.clientY > box.bottom) return null
    const x = ((event.clientX - box.left) / box.width) * WIDTH
    if (x < GUTTER) return null
    const minute = this.minuteFrom(x)
    return minute > this.cutValue ? null : minute
  }

  // ---- the day's length and its clock ------------------------------------

  get length() {
    return this.dayValue.length ?? MINUTES
  }

  minuteFrom(x) {
    const last = Math.max(0, this.length - 1)
    return Math.min(last, Math.max(0, Math.round(((x - GUTTER) / PLOT) * this.length)))
  }

  // Minutes from this date's own midnight on the wall at an elapsed minute:
  // negative while the clock still read the day before, past 1440 once it
  // read the next.
  wall(minute) {
    const segments = this.dayValue.segments ?? [[0, 0]]
    let segment = segments[0]
    for (const candidate of segments) {
      if (candidate[0] <= minute) segment = candidate
      else break
    }
    return segment[1] + (minute - segment[0])
  }

  // "9:00 pm · 1 Jan" where the clock was on another date (the design's dclk).
  time(minute) {
    const wall = this.wall(minute)
    const text = clock(((wall % MINUTES) + MINUTES) % MINUTES, this.clockValue)
    const offset = Math.floor(wall / MINUTES)
    const date = offset === 0 ? null : this.dayValue.dates?.[offset]
    return date ? `${text} · ${date}` : text
  }

  // ---- the jump marker --------------------------------------------------

  // The card was filled by the server; this only places it, and shows the
  // dashed line under the badge. While it is open the glucose readout keeps
  // out of the way, the way it does for an adjustment's card.
  jumpEnter(event) {
    const block = event.currentTarget.closest(".chart-block")
    const tip = block?.querySelector("[data-day-jump-tip]")
    if (!tip) return

    const left = parseFloat(tip.dataset.left)
    tip.style.left = `${left}%`
    tip.style.transform = left < JUMP_TIP_EDGE_PCT ? "translateX(-10px)"
      : left > 100 - JUMP_TIP_EDGE_PCT ? "translateX(calc(-100% + 10px))" : "translateX(-50%)"
    tip.hidden = false
    block.querySelector("[data-day-jump-line]")?.removeAttribute("hidden")

    this.jumpHovered = true
    this.hide(block)
  }

  jumpLeave(event) {
    const block = event.currentTarget.closest(".chart-block")
    const tip = block?.querySelector("[data-day-jump-tip]")
    if (tip) tip.hidden = true
    block?.querySelector("[data-day-jump-line]")?.setAttribute("hidden", "")
    this.jumpHovered = false
  }

  // ---- the adjustments lane ---------------------------------------------

  // Everything the card says was rendered onto the rect by the server. This
  // reads attributes and builds text nodes; it fetches nothing and writes no
  // markup (SPEC §7.3).
  adjustEnter(event) {
    const rect = event.currentTarget
    const tip = this.adjustTip(rect)
    if (!tip) return

    tip.querySelector("[data-adjust-tip-family]").textContent = rect.dataset.adjFamily
    tip.querySelector("[data-adjust-tip-name]").textContent = rect.dataset.adjName
    tip.querySelector("[data-adjust-tip-when]").textContent = rect.dataset.adjWhen
    this.fillMetrics(tip.querySelector("[data-adjust-tip-metrics]"), rect.dataset.adjRows)

    // The pill's own left edge, as a fraction of the plot, so the card starts
    // where the run started. Past 72% it would run off the right, so it flips
    // to open leftwards instead.
    const left = (parseFloat(rect.getAttribute("x")) / WIDTH) * 100
    tip.style.left = `${left}%`
    tip.style.top = `${this.adjustTipTop(rect)}px`
    tip.style.transform = left > ADJUST_TIP_FLIP_PCT ? "translateX(-100%)" : "none"
    tip.hidden = false

    // The pill wins: the glucose readout behind the card goes, and stays gone
    // until the pointer leaves the pill. Without the flag a pointermove landing
    // on the block after this would put it straight back.
    this.adjustHovered = true
    const block = rect.closest(".chart-block")
    if (block) this.hide(block)
  }

  adjustLeave(event) {
    const tip = this.adjustTip(event.currentTarget)
    if (tip) tip.hidden = true
    this.adjustHovered = false
  }

  adjustTip(rect) {
    return rect.closest(".chart-block")?.querySelector("[data-adjust-tip]")
  }

  // Under the row the pill sits in, so a card never covers the pill it explains
  // — the lane's viewBox scales to the page, so the row's height has to be
  // measured rather than assumed.
  adjustTipTop(rect) {
    const svg = rect.ownerSVGElement
    const scale = svg.getBoundingClientRect().height / svg.viewBox.baseVal.height
    const bottom = parseFloat(rect.getAttribute("y")) + parseFloat(rect.getAttribute("height"))
    return bottom * scale + ADJUST_TIP_GAP
  }

  fillMetrics(container, json) {
    container.replaceChildren()
    let rows = []
    try {
      rows = JSON.parse(json ?? "[]")
    } catch {
      rows = []
    }
    for (const [label, value] of rows) {
      const row = document.createElement("span")
      row.className = "chart-tip__metric"
      const name = document.createElement("span")
      name.textContent = label
      const number = document.createElement("span")
      number.textContent = value
      row.append(name, number)
      container.append(row)
    }
  }

  // ---- the phone's scrub bar --------------------------------------------

  // Bound to the whole stack, and the charts are inside it, so this and hover()
  // both see every move. Exactly one of them acts.
  move(event) {
    if (!this.compact) return

    const point = event.touches ? event.touches[0] : event
    if (!point) return

    const box = this.stackTarget.getBoundingClientRect()
    // The same vertical bounds as the pointer, on the same reasoning: a finger
    // below the stack has left the day (Timeline.md §4).
    if (point.clientY > box.bottom) return this.clear()
    const x = ((point.clientX - box.left) / box.width) * WIDTH
    if (x < GUTTER) return this.clear()

    const minute = this.minuteFrom(x)
    if (minute > this.cutValue) return this.clear()

    const reading = this.nearestReading(minute)
    if (!reading) return this.clear()

    if (event.cancelable && event.touches) event.preventDefault()
    this.show(reading, minute)
  }

  clear() {
    this.guideTarget.hidden = true
    this.barTarget.hidden = true
    if (this.hasHintTarget) this.hintTarget.hidden = false
  }

  show(reading, minute) {
    const [readingMinute, mgdl] = reading
    const left = `${(this.plotX(readingMinute) / WIDTH) * 100}%`

    this.guideTarget.hidden = false
    this.guideTarget.style.left = left
    if (this.hasHintTarget) this.hintTarget.hidden = true

    this.barTarget.hidden = false
    this.timeTarget.textContent = this.time(readingMinute)
    this.glucoseTarget.textContent = this.format(mgdl)
    this.bolusReadoutTarget.textContent = this.bolusNear(minute)
    this.basalReadoutTarget.textContent = this.basalAt(minute)

    const board = this.onBoardAt(minute)
    if (this.hasIobReadoutTarget) {
      this.iobReadoutTarget.textContent = board ? `${this.units(board.iob)} U` : "—"
    }
    if (this.hasCobReadoutTarget) {
      const cob = board?.cob
      this.cobReadoutTarget.textContent = cob === null || cob === undefined ? "—" : `${Math.round(cob)} g`
    }
    // On a phone there is no room for the hover card, so the name of whatever
    // was running is the whole of it — and the name is the half that answers
    // the question (SPEC §8.3.5).
    if (this.hasAdjustReadoutTarget) {
      this.adjustReadoutTarget.textContent = this.adjustmentAt(minute) ?? "—"
    }
  }

  // The last adjustment to have started wins, the way the lane itself reads it:
  // presets are activated one on top of another, and the newest is in force.
  adjustmentAt(minute) {
    let best = null
    for (const [from, to, name] of this.adjustmentsValue) {
      if (minute >= from && minute < to && (best === null || from >= best[0])) {
        best = [from, name]
      }
    }
    return best?.[1] ?? null
  }

  get compact() {
    return window.innerWidth < BAR_LAYOUT_MAX
  }

  // ---- lookups ----------------------------------------------------------

  nearestReading(minute) {
    let best = null
    let distance = Infinity
    for (const sample of this.readingsValue) {
      const gap = Math.abs(sample[0] - minute)
      if (gap < distance) {
        distance = gap
        best = sample
      }
    }
    return best
  }

  bolusNear(minute) {
    const units = this.bolusesValue
      .filter((sample) => Math.abs(sample[0] - minute) <= BOLUS_WINDOW_MIN)
      .reduce((total, sample) => total + sample[1], 0)
    return units > 0 ? `${units.toFixed(2)} U` : "—"
  }

  basalAt(minute) {
    const segment = this.basalsValue.find(
      (sample) => minute >= sample[0] && minute < sample[0] + sample[1]
    )
    return segment ? `${segment[2].toFixed(2)} U/hr` : "—"
  }

  // ---- formatting -------------------------------------------------------

  tone(mgdl) {
    if (mgdl < VERY_LOW_MGDL) return "vlow"
    if (mgdl < this.lowValue) return "low"
    if (mgdl <= this.highValue) return "target"
    if (mgdl <= VERY_HIGH_MGDL) return "high"
    return "vhigh"
  }

  format(mgdl) {
    if (!this.mmolValue) return String(Math.round(mgdl))
    return (mgdl / 18.0182).toFixed(1)
  }

  // The loop's net insulin on board goes below zero, so this one renders a
  // minus sign — the typographic one, not the hyphen toFixed hands back.
  units(value) {
    return value.toFixed(2).replace("-", "−")
  }
}
