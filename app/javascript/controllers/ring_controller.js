import { Controller } from "@hotwired/stimulus"
import { EASING, reducedMotion } from "controllers/fold"

// A little longer than a fold: the ring is the one thing on the screen that
// says how far through the wizard you are, and it is worth watching travel.
const RING_MS = 450

// The onboarding progress ring, travelling from where it was on the step
// before to where it is now (SPEC §8.1).
//
// This was SVG's own `<animate>`, and it could not help but flinch. A
// presentation attribute has to hold *something* while the document parses,
// and whichever value it holds is wrong for one of the two cases: hold the
// destination and the ring is painted full, then yanked back a third of the
// way when SMIL starts and re-fills — measured, `39.1 → 26.1 → 39.1`, which
// is the bounce observed in testing; hold the start and a browser that never runs the
// animation shows the wrong progress for ever.
//
// A scripted animation has no such problem: its first keyframe applies before
// the next paint, so the attribute can stay at the destination — right when
// nothing runs — and the travel still begins where it should. It is the same
// reason the rail tile's fold does not flash.
export default class extends Controller {
  static values = { from: Number, to: Number, circumference: Number }

  connect() {
    if (this.fromValue === this.toValue) return
    if (!this.element.animate || reducedMotion()) return

    this.animation = this.element.animate(
      { strokeDasharray: [ this.dash(this.fromValue), this.dash(this.toValue) ] },
      { duration: RING_MS, easing: EASING }
    )
  }

  disconnect() {
    this.animation?.cancel()
    this.animation = null
  }

  // The arc, then the rest of the circle: the gap has to be in the pair or
  // the dash repeats round the ring.
  dash(length) {
    return `${length} ${this.circumferenceValue}`
  }
}
