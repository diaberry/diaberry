import { Controller } from "@hotwired/stimulus"
import * as daySeries from "controllers/day_series"

// Reading a day on a phone (SPEC §8.3.7). A finger on the charts reads the
// minute under it: the big number, the line saying when, the adjustment
// running, the four headings, one dashed cursor through every plot and a ring
// on the glucose trace. Lifting it puts everything back.
//
// Every number shown was rendered into the page by the server, and the text
// each piece has at rest is written beside it (`data-idle`), so restoring is
// copying words back rather than working them out again. This never fetches.
//
// Nothing here is remembered between events: the window moves at each
// three-hour mark and the page is patched in place every minute, so the window,
// the cut and the idle strings are read off the page each time they are used.
//
// A tap is a different thing from a read. A pill in the adjustments lane, the
// clock change's badge and the chip naming what is running each carry what their
// popup says (`data-detail-*`, the strings the desktop's hover card is built
// from); a tap puts them in one dialog as text nodes. The popup is the dialog the
// app already has, and while it is open the live refresh waits.
//
// The pointer is a pointer, not a touch: the stack is `touch-action: pan-y`,
// so a horizontal drag is ours and a vertical one is the browser's, which
// ends it with a pointercancel. A mouse reads the day by hovering, so Safari's
// responsive mode behaves like a finger.
const GAP_MIN = 15
const SENSOR_CEILING_MGDL = 400
// A dose is named when the finger is this close to it.
const DOSE_REACH_PX = 14
const LABEL_EDGE_PCT = 80

export default class extends Controller {
  static targets = [
    "stack", "plot", "value", "when", "chip", "chipName", "iob", "cob", "basalRate", "basalTotal",
    "bolusTotal", "dose", "doseLabel", "cursor", "ring",
    "detail", "detailEyebrow", "detailName", "detailWhen", "detailRows"
  ]
  static values = {
    // [minute, mgdl, percent down the plot] for every reading.
    readings: { type: Array, default: [] },
    // [minute, units], [start, length, rate], [minute, iob, cob], [from, to, name]
    boluses: { type: Array, default: [] },
    basals: { type: Array, default: [] },
    onboard: { type: Array, default: [] },
    adjustments: { type: Array, default: [] },
    carbs: { type: Boolean, default: false },
    mmol: { type: Boolean, default: true },
    low: Number,
    high: Number,
    // Where today stops (the whole day, on one that is over), and how much of
    // the day the plots cover.
    cut: Number,
    window: Number,
    // { length, segments: [[elapsed, wall]], dates: { "-1": "1 Jan", … } }
    day: { type: Object, default: {} },
    clock: { type: String, default: "12h" },
    // The range colours, by bucket, from Glucose::Buckets.
    fills: { type: Object, default: {} }
  }

  disconnect() {
    this.pressed = false
  }

  down(event) {
    if (event.pointerType === "mouse" && event.button !== 0) return
    // A press on a pill or the badge is a tap, not the start of a read.
    if (event.target.closest("[data-detail-name]")) return
    this.pressed = true
    // Keeps the drag ours when the finger leaves the stack's edge.
    if (event.pointerType !== "mouse") this.stackTarget.setPointerCapture?.(event.pointerId)
    this.read(event)
  }

  move(event) {
    if (event.pointerType === "mouse" || this.pressed) this.read(event)
  }

  // A finger lifted, or the browser taking the gesture for a scroll.
  up() {
    this.pressed = false
    this.rest()
  }

  leave(event) {
    if (event.pointerType === "mouse") this.up()
  }

  read(event) {
    const minute = this.minuteAt(event.clientX)
    if (minute === null) return this.rest()
    this.show(minute)
  }

  // The minute under the finger across the window, or null past the cut: there
  // is nothing to read in a future that has not happened.
  minuteAt(clientX) {
    const box = this.plotTarget.getBoundingClientRect()
    if (!box.width) return null
    const share = Math.min(1, Math.max(0, (clientX - box.left) / box.width))
    const minute = Math.round(share * this.windowValue)
    return minute > this.cutValue ? null : minute
  }

  // ---- the detail popup ----------------------------------------------------

  openDetail(event) {
    const data = event.currentTarget.dataset
    if (!data.detailName) return
    event.preventDefault()

    this.detailEyebrowTarget.textContent = data.detailFamily ?? ""
    this.detailNameTarget.textContent = data.detailName
    this.detailWhenTarget.textContent = data.detailWhen ?? ""
    this.fillRows(this.detailRowsTarget, data.detailRows)
    this.detailTarget.showModal()
  }

  // Text nodes only; the server wrote every word.
  fillRows(container, json) {
    container.replaceChildren()
    let rows = []
    try {
      rows = JSON.parse(json ?? "[]")
    } catch {
      rows = []
    }
    for (const [label, value] of rows) {
      const row = document.createElement("span")
      row.className = "detail__row"
      const name = document.createElement("span")
      name.textContent = label
      const number = document.createElement("span")
      number.textContent = value
      row.append(name, number)
      container.append(row)
    }
  }

  // ---- reading a minute ---------------------------------------------------

  show(fingerMinute) {
    const reading = daySeries.nearestWithin(this.readingsValue, fingerMinute, GAP_MIN)
    // Everything below is read at the reading under the finger when there is
    // one, so the number, the cursor and the ring are about the same moment.
    const minute = reading ? reading[0] : fingerMinute
    this.element.setAttribute("data-scrubbing", "")

    this.showNumber(reading, minute)
    this.showChip(minute)
    this.showOnBoard(minute)
    this.showBasal(minute)
    this.showBolus(minute)
    this.moveCursor(minute, reading)
  }

  showNumber(reading, minute) {
    const when = daySeries.time(this.dayValue, minute, this.clockValue)
    if (reading) {
      const mgdl = reading[1]
      this.valueTarget.textContent = mgdl >= SENSOR_CEILING_MGDL ? "HIGH" : daySeries.formatGlucose(mgdl, this.mmolValue)
      this.valueTarget.dataset.tone = daySeries.tone(mgdl, this.lowValue, this.highValue)
      this.whenTarget.textContent = when
    } else {
      this.valueTarget.textContent = "—"
      this.valueTarget.dataset.tone = "gap"
      this.whenTarget.textContent = `${when} · no sensor data`
    }
  }

  // Whatever was running at that moment, named.
  showChip(minute) {
    const name = daySeries.adjustmentAt(this.adjustmentsValue, minute)
    this.chipTarget.hidden = !name
    this.chipNameTarget.textContent = name ?? ""
  }

  showOnBoard(minute) {
    const board = daySeries.onBoardAt(this.onboardValue, minute)
    if (this.hasIobTarget) {
      this.write(this.iobTarget, board ? `${daySeries.units(board.iob)} U` : "—")
    }
    if (this.hasCobTarget) {
      const cob = board?.cob
      this.write(this.cobTarget, cob === null || cob === undefined ? "—" : `${Math.round(cob)} g`)
    }
  }

  showBasal(minute) {
    const segment = daySeries.basalSegment(this.basalsValue, minute)
    this.basalRateTarget.hidden = false
    this.basalRateTarget.textContent = segment ? `${segment[2].toFixed(2)} U/hr` : "—"
    this.basalTotalTarget.textContent = `${daySeries.basalUnitsUntil(this.basalsValue, minute).toFixed(1)} U so far`
  }

  // The doses so far, and the dose under the finger, named where it stands. A
  // day with none keeps saying so.
  showBolus(minute) {
    if (this.bolusesValue.length) {
      const total = daySeries.bolusUnitsUntil(this.bolusesValue, minute)
      this.bolusTotalTarget.textContent = `${total.toFixed(1)} U so far`
    }

    const box = this.plotTarget.getBoundingClientRect()
    const reach = box.width ? (DOSE_REACH_PX / box.width) * this.windowValue : 0
    const near = daySeries.nearestWithin(this.bolusesValue, minute, reach)

    for (const line of this.doseTargets) {
      line.classList.toggle("is-near", !!near && Number(line.dataset.minute) === near[0] && Number(line.dataset.units) === near[1])
    }
    if (near) {
      const share = this.share(near[0])
      const label = this.doseLabelTarget
      label.textContent = `${near[1].toFixed(1)} U`
      label.setAttribute("x", `${share}%`)
      label.setAttribute("dx", share > LABEL_EDGE_PCT ? -6 : 6)
      label.setAttribute("text-anchor", share > LABEL_EDGE_PCT ? "end" : "start")
      label.removeAttribute("hidden")
    } else {
      this.doseLabelTarget.setAttribute("hidden", "")
    }
  }

  // An SVG element does not implement the hidden property: the attribute is the
  // thing to move.
  moveCursor(minute, reading) {
    const x = `${this.share(minute)}%`
    this.cursorTarget.setAttribute("x1", x)
    this.cursorTarget.setAttribute("x2", x)
    this.cursorTarget.removeAttribute("hidden")

    if (!reading) return this.ringTarget.setAttribute("hidden", "")
    const tone = daySeries.tone(reading[1], this.lowValue, this.highValue)
    this.ringTarget.setAttribute("cx", `${this.share(reading[0])}%`)
    this.ringTarget.setAttribute("cy", `${reading[2]}%`)
    this.ringTarget.setAttribute("stroke", this.fillsValue[tone] ?? "")
    this.ringTarget.removeAttribute("hidden")
  }

  // ---- putting it back ----------------------------------------------------

  rest() {
    this.element.removeAttribute("data-scrubbing")

    this.valueTarget.textContent = this.valueTarget.dataset.idle
    this.valueTarget.dataset.tone = this.valueTarget.dataset.idleTone
    this.whenTarget.textContent = this.whenTarget.dataset.idle

    const running = this.chipTarget.dataset.idle
    this.chipTarget.hidden = !running
    this.chipNameTarget.textContent = running

    if (this.hasIobTarget) this.restore(this.iobTarget)
    if (this.hasCobTarget) this.restore(this.cobTarget)
    this.restore(this.basalRateTarget)
    this.restore(this.basalTotalTarget)
    this.restore(this.bolusTotalTarget)
    this.basalRateTarget.hidden = !this.basalRateTarget.dataset.idle

    for (const line of this.doseTargets) line.classList.remove("is-near")
    this.doseLabelTarget.setAttribute("hidden", "")

    const at = this.cursorTarget.dataset.idleX
    if (at) {
      this.cursorTarget.setAttribute("x1", at)
      this.cursorTarget.setAttribute("x2", at)
      this.cursorTarget.removeAttribute("hidden")
    } else {
      this.cursorTarget.setAttribute("hidden", "")
    }

    const ring = this.ringTarget.dataset
    if (ring.idleCx) {
      this.ringTarget.setAttribute("cx", ring.idleCx)
      this.ringTarget.setAttribute("cy", ring.idleCy)
      this.ringTarget.setAttribute("stroke", ring.idleStroke)
      this.ringTarget.removeAttribute("hidden")
    } else {
      this.ringTarget.setAttribute("hidden", "")
    }
  }

  // ---- small things -------------------------------------------------------

  // A heading value with its key: shown while a finger is on the chart.
  write(target, text) {
    target.textContent = text
    const key = target.closest(".phone-key")
    if (key) key.hidden = false
  }

  restore(target) {
    const idle = target.dataset.idle ?? ""
    target.textContent = idle
    const key = target.closest(".phone-key")
    if (key && target.matches("[data-day-phone-target=iob], [data-day-phone-target=cob]")) key.hidden = idle === ""
  }

  // A minute as a share of the window, as the server wrote the idle ones.
  share(minute) {
    return this.windowValue ? ((minute / this.windowValue) * 100).toFixed(2) : "0"
  }
}
