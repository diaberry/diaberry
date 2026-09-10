import { Controller } from "@hotwired/stimulus"
import { fold, unfold, reducedMotion } from "controllers/fold"

// A panel opened from somewhere else on the page — the report builder's "Select
// what is included", where the design puts the toggle in the heading row and
// the panel below the presets.
//
// `swap` is for the case where the panel does not open *under* what it belongs
// to but *instead of* it: a share row's ✕ puts a question where the row's own
// buttons were, and Cancel puts them back (SPEC §8.9).
export default class extends Controller {
  static targets = ["panel", "toggle", "swap"]
  // `fold` is opt-in: a panel that opens *instead of* something else swaps two
  // things of about the same height, and animating that reads as a stutter
  // rather than an opening.
  static values = { openLabel: String, closeLabel: String, fold: Boolean }

  toggle(event) {
    event?.preventDefault()
    // Shut while it is on its way out: the panel is still in the flow for the
    // length of the collapse, and a second press inside that window is asking
    // for it back.
    const opening = this.panelTarget.hidden || Boolean(this.closing)
    const was = this.panelTarget.getBoundingClientRect().height
    this.panelTarget.hidden = !opening
    this.swapTargets.forEach((group) => { group.hidden = opening })
    this.toggleTarget.setAttribute("aria-expanded", String(opening))

    // Only where the toggle is a word. A toggle that is a glyph declares no
    // labels, and this used to write the empty default over it — one click on a
    // share row's ✕ erased the ✕, and Cancel wrote the same nothing back, so
    // the row lost its cross until the page was reloaded.
    if (this.hasOpenLabelValue && this.hasCloseLabelValue) {
      this.toggleTarget.textContent = opening ? this.closeLabelValue : this.openLabelValue
    }

    if (this.foldValue) this.travel(opening, was)
  }

  // Nothing here is server-rendered, so both directions can animate: the panel
  // is in the document either way, and closing simply keeps it there until it
  // has finished going.
  travel(opening, was) {
    const panel = this.panelTarget
    if (!panel.animate || reducedMotion()) return this.settled(opening)

    this.settled(opening)

    if (opening) {
      // From wherever it is, not from nothing: a press inside a collapse is
      // asking for the panel back, and it is halfway shut when that happens.
      this.animation = fold(panel, was, panel.getBoundingClientRect().height)
      this.animation.finished.then(() => this.settled(true), () => {})
    } else {
      panel.hidden = false
      this.closing = this.animation = fold(panel, was, 0, { fill: "forwards" })
      this.closing.finished.then(() => this.settled(false), () => {})
    }
  }

  // Where every fold ends: the panel showing or not, on its own terms, with
  // nothing left clipping it or holding it shut.
  settled(open) {
    this.animation?.cancel()
    this.animation = this.closing = null
    unfold(this.panelTarget)
    this.panelTarget.hidden = !open
  }
}
