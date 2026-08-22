import { Controller } from "@hotwired/stimulus"

// Reading a slot of the hour-by-hour chart: the half hour it covers, the
// median, and how wide the usual spread was (SPEC §8.4.6).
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
    const slot = event.currentTarget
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
    this.tipTarget.style.left = `${((centre - chart.left) / chart.width) * 100}%`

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
