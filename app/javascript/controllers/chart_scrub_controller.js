import { Controller } from "@hotwired/stimulus"

// Reading a day. On a wide screen each chart answers the pointer on its own —
// a crosshair inside its own plot and a card above it, which is what the
// design does. Under 860px a drag across all four fills the sticky bar
// instead, the one real behaviour switch on this screen (SPEC §8.3).
//
// Every number shown was rendered into the page by the server. This never
// fetches anything.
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

export default class extends Controller {
  static targets = [
    "stack", "guide", "bar", "hint", "time", "glucose", "bolusReadout", "basalReadout",
    "iobReadout", "cobReadout"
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
    // Where today stops. The plot is a whole day wide, so on today the right of
    // it is a future with nothing in it to read (SPEC §8.3).
    cut: { type: Number, default: MINUTES }
  }

  // ---- one chart at a time, on a wide screen ----------------------------

  hover(event) {
    const block = event.currentTarget
    if (this.compact) return this.hide(block)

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
    return { minute: at, time: this.clock(at), value: `${this.format(mgdl)} ${this.unitValue}`,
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
    return { minute: best[0], time: this.clock(best[0]),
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
    return { minute: minute, time: `${this.clock(start)} to ${this.clock(start + length)}`,
             value: `${rate.toFixed(2)} U/hr`, tone: "basal" }
  }

  // Unlike the other three this one is a continuous curve, so the card follows
  // the pointer rather than snapping to the nearest sample: the value is read
  // between the two samples the pointer sits between. Where the loop said
  // nothing there is no card at all.
  onboardReadout(minute) {
    const at = this.onBoardAt(minute)
    if (!at) return null

    const readout = { minute: minute, time: this.clock(minute),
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
    return GUTTER + (minute / MINUTES) * PLOT
  }

  plotTop(block, plot) {
    return plot.getBoundingClientRect().top - block.getBoundingClientRect().top
  }

  minuteAt(event, block) {
    const box = block.querySelector("svg.chart").getBoundingClientRect()
    const x = ((event.clientX - box.left) / box.width) * WIDTH
    if (x < GUTTER) return null
    const minute = Math.min(MINUTES - 1, Math.max(0, Math.round(((x - GUTTER) / PLOT) * MINUTES)))
    return minute > this.cutValue ? null : minute
  }

  // ---- the phone's scrub bar --------------------------------------------

  // Bound to the whole stack, and the charts are inside it, so this and hover()
  // both see every move. Exactly one of them acts.
  move(event) {
    if (!this.compact) return

    const point = event.touches ? event.touches[0] : event
    if (!point) return

    const box = this.stackTarget.getBoundingClientRect()
    const x = ((point.clientX - box.left) / box.width) * WIDTH
    if (x < GUTTER) return this.clear()

    const minute = Math.min(MINUTES - 1, Math.max(0, Math.round(((x - GUTTER) / PLOT) * MINUTES)))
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
    const left = `${((GUTTER + (readingMinute / MINUTES) * PLOT) / WIDTH) * 100}%`

    this.guideTarget.hidden = false
    this.guideTarget.style.left = left
    if (this.hasHintTarget) this.hintTarget.hidden = true

    this.barTarget.hidden = false
    this.timeTarget.textContent = this.clock(readingMinute)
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

  clock(minute) {
    const wrapped = ((minute % MINUTES) + MINUTES) % MINUTES
    const hour = Math.floor(wrapped / 60)
    const meridiem = hour < 12 ? "am" : "pm"
    const display = hour % 12 === 0 ? 12 : hour % 12
    return `${display}:${String(wrapped % 60).padStart(2, "0")} ${meridiem}`
  }
}
