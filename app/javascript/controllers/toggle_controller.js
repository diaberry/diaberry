import { Controller } from "@hotwired/stimulus"

// --dur-base and a little, and the curve the rest of the app folds on.
const TRAVEL_MS = 200
const EASING = "cubic-bezier(.22,.61,.36,1)"

// A switch that moves when it is pressed, and goes on moving through the render
// that answers it (SPEC §8.7).
//
// The report builder's toggles are links, and a frame render *replaces* its
// children — so the switch that came back was a new element already at its
// destination, and a CSS transition has nothing to travel from. Measured frame
// by frame, it went `0 4.5 18`: four and a half pixels of an eighteen pixel
// journey, then a jump.
//
// So this does it in two halves. The class goes on under the press, which
// starts the CSS transition; then the arriving element picks the same journey
// up where the old one was, by winding one animation forward to the time
// already spent. Neither half delays the link: the form's hidden fields and the
// preset cards are still the server's, still updated as fast as they ever were,
// and pressing Make report a moment after a switch still makes the report the
// switches show. (A first attempt held the navigation back until the travel
// finished, and that is exactly what it broke.)
//
// `data-turbo-permanent` on the knob does not help — Turbo takes a permanent
// element out of the document and puts it back, which cancels a running
// transition — and `refresh="morph"` on the frame is for page refreshes, not
// for a frame's own navigations. Both were tried and measured.
export default class extends Controller {
  static values = { key: String }

  flip() {
    const on = !this.element.classList.contains("toggle--on")
    this.element.classList.toggle("toggle--on", on)
    this.element.setAttribute("aria-pressed", String(on))
    document.documentElement.dataset.toggleFlip = `${this.keyValue} ${performance.now()}`
  }

  connect() {
    const flip = document.documentElement.dataset.toggleFlip
    if (!flip) return

    const [ key, at ] = flip.split(" ")
    if (key !== this.keyValue) return
    delete document.documentElement.dataset.toggleFlip

    const spent = performance.now() - Number(at)
    if (spent >= TRAVEL_MS || this.reducedMotion) return

    const knob = this.element.firstElementChild
    if (!knob?.animate) return

    const travel = getComputedStyle(this.element).getPropertyValue("--travel").trim()
    const home = this.element.classList.contains("toggle--on") ? [ "0px", travel ] : [ travel, "0px" ]
    const animation = knob.animate(
      home.map((x) => ({ transform: `translateX(${x})` })),
      { duration: TRAVEL_MS, easing: EASING }
    )
    animation.currentTime = spent
  }

  get reducedMotion() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
  }
}
