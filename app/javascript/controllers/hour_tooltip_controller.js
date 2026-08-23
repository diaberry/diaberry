import { Controller } from "@hotwired/stimulus"

// Reading a slot of the hour-by-hour chart: the half hour it covers, the
// median, and how wide the usual spread was (SPEC §8.4.6).
//
// A pointer entering a slot is enough on a wide screen. A finger never enters
// anything — the first touch captures the pointer, so every later move belongs
// to the slot it started in and pointerenter fires exactly once — so a drag is
// answered by looking up which slot the finger is over, the way the day's
// charts do it (SPEC §8.3).
// The axis gutter and the day, in the viewBox units the server drew in
// (Charts::DayGeometry).
const GUTTER = 46
const MINUTES = 1440
// The same switch the day's charts make: above this the readout is a card that
// follows the slot, below it a bar across the top of the plot (SPEC §8.4).
const BAR_LAYOUT_MAX = 860

export default class extends Controller {
  static targets = ["slot", "tip", "span", "median", "spread", "crosshair"]
  static values = { mmol: { type: Boolean, default: true }, unit: String, full: Boolean }

  connect() {
    this.slotTargets.forEach((slot) => {
      slot.addEventListener("pointerenter", this.show)
      slot.addEventListener("pointerleave", this.hide)
    })
  }

  disconnect() {
    this.slotTargets.forEach((slot) => {
      slot.removeEventListener("pointerenter", this.show)
      slot.removeEventListener("pointerleave", this.hide)
    })
  }

  show = (event) => {
    this.render(event.currentTarget)
  }

  // The whole chart's drag, in one handler: touchstart, touchmove and the
  // pointer events a stylus sends. Nothing is fetched; the slots carry their
  // own numbers.
  scrub(event) {
    const point = event.touches ? event.touches[0] : event
    const plot = this.plot
    if (!point || !plot) return

    const box = plot.getBoundingClientRect()
    const x = ((point.clientX - box.left) / box.width) * plot.viewBox.baseVal.width
    const span = plot.viewBox.baseVal.width - GUTTER
    if (x < GUTTER) return this.hide()

    const minute = Math.min(MINUTES - 1, Math.max(0, ((x - GUTTER) / span) * MINUTES))
    const slot = this.slotTargets.find(
      (candidate) => minute >= +candidate.dataset.from && minute < +candidate.dataset.to
    )
    if (!slot) return this.hide()

    // The page still scrolls with a vertical drag: touch-action:pan-y leaves a
    // sideways one to us, and this is the only kind that gets here.
    if (event.cancelable && event.touches) event.preventDefault()
    this.render(slot)
  }

  get compact() {
    return window.innerWidth < BAR_LAYOUT_MAX
  }

  get plot() {
    return this.slotTargets[0]?.closest("svg")
  }

  render = (slot) => {
    const data = slot.dataset

    this.spanTarget.textContent = `${this.clock(+data.from)} – ${this.clock(+data.to)}`
    this.medianTarget.textContent = `${this.format(+data.median)} ${this.unitValue}`
    this.spreadTarget.textContent = this.fullValue
      ? `lowest ${this.format(+data.p0)}, highest ${this.format(+data.p100)}`
      : `usually ${this.format(+data.p10)} to ${this.format(+data.p90)}`

    const plot = slot.closest("svg")
    const box = slot.getBoundingClientRect()
    const chart = plot.getBoundingClientRect()
    const centre = box.left + box.width / 2

    this.tipTarget.hidden = false
    // The bar spans the plot, so it is left where the stylesheet put it — an
    // inline left would outrank that and squeeze it against the right edge.
    this.tipTarget.style.left = this.compact
      ? ""
      : `${((centre - chart.left) / chart.width) * 100}%`

    if (this.hasCrosshairTarget) {
      // In viewBox units, where the line lives.
      const x = ((centre - chart.left) / chart.width) * plot.viewBox.baseVal.width
      // The attribute, not the property: SVG elements do not have `hidden`.
      this.crosshairTarget.removeAttribute("hidden")
      this.crosshairTarget.setAttribute("x1", x)
      this.crosshairTarget.setAttribute("x2", x)
    }
  }

  hide = () => {
    this.tipTarget.hidden = true
    if (this.hasCrosshairTarget) this.crosshairTarget.setAttribute("hidden", "")
  }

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
