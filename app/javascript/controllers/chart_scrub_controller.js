import { Controller } from "@hotwired/stimulus"

// Reading a day by dragging across it. On a wide screen the readout is a
// floating tooltip over the charts; under 860px it is a sticky bar above them,
// which is the one real behaviour switch on this screen (PLAN §8.3).
//
// Every number it shows was rendered into the page by the server. This never
// fetches anything.
const WIDTH = 1000
const GUTTER = 46
const PLOT = WIDTH - GUTTER
const MINUTES = 1440
const BAR_LAYOUT_MAX = 860
const BOLUS_WINDOW_MIN = 15

export default class extends Controller {
  static targets = [
    "stack", "guide", "bar", "hint", "time", "glucose", "bolusReadout", "basalReadout",
    "tip", "tipTime", "tipValue"
  ]
  static values = {
    readings: { type: Array, default: [] },
    boluses: { type: Array, default: [] },
    basals: { type: Array, default: [] },
    unit: String,
    mmol: { type: Boolean, default: true }
  }

  move(event) {
    const point = event.touches ? event.touches[0] : event
    if (!point) return

    const box = this.stackTarget.getBoundingClientRect()
    const x = ((point.clientX - box.left) / box.width) * WIDTH
    if (x < GUTTER) return this.clear()

    const minute = Math.min(MINUTES - 1, Math.max(0, Math.round(((x - GUTTER) / PLOT) * MINUTES)))
    const reading = this.nearestReading(minute)
    if (!reading) return this.clear()

    if (event.cancelable && event.touches) event.preventDefault()
    this.show(reading, minute)
  }

  clear() {
    this.guideTarget.hidden = true
    this.tipTarget.hidden = true
    this.barTarget.hidden = true
    if (this.hasHintTarget) this.hintTarget.hidden = false
  }

  // ---- readout ----------------------------------------------------------

  show(reading, minute) {
    const [readingMinute, mgdl] = reading
    const left = `${((GUTTER + (readingMinute / MINUTES) * PLOT) / WIDTH) * 100}%`

    this.guideTarget.hidden = false
    this.guideTarget.style.left = left
    if (this.hasHintTarget) this.hintTarget.hidden = true

    const time = this.clock(readingMinute)
    const value = this.format(mgdl)

    if (this.compact) {
      this.barTarget.hidden = false
      this.tipTarget.hidden = true
      this.timeTarget.textContent = time
      this.glucoseTarget.textContent = value
      this.bolusReadoutTarget.textContent = this.bolusNear(minute)
      this.basalReadoutTarget.textContent = this.basalAt(minute)
    } else {
      this.barTarget.hidden = true
      this.tipTarget.hidden = false
      this.tipTarget.style.left = left
      this.tipTimeTarget.textContent = time
      this.tipValueTarget.textContent = `${value} ${this.unitValue}`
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

  format(mgdl) {
    if (!this.mmolValue) return String(Math.round(mgdl))
    return (mgdl / 18.0182).toFixed(1)
  }

  clock(minute) {
    const hour = Math.floor(minute / 60) % 24
    const meridiem = hour < 12 ? "am" : "pm"
    const display = hour % 12 === 0 ? 12 : hour % 12
    return `${display}:${String(minute % 60).padStart(2, "0")} ${meridiem}`
  }
}
