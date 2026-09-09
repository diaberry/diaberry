import { Controller } from "@hotwired/stimulus"

// --dur-slow, the same fold the rail's Time in range tile uses. A number here
// because an animation cannot read a custom property.
const FOLD_MS = 280

// A turbo frame that changes size without the page jumping (SPEC §8.10).
//
// Turbo swaps a frame's children in one go, so a block that was 256px tall and
// is now 158 simply is 158 — the card snaps, and the dialog around it snaps
// with it. This animates between the two heights, and it has to be measured
// because only the browser knows how tall the other view is (the same reason
// `collapse` measures the rail tile).
//
// The swap is intercepted rather than watched: `turbo:frame-render` arrives a
// few frames *after* the children have changed — Turbo waits for a repaint of
// its own — so a fold started there had already been beaten to the screen by
// the new height. `event.detail.render` is Turbo's own hook for taking the swap
// over, and running the measurement inside it puts both heights in one task,
// where nothing can be painted between them.
export default class extends Controller {
  connect() {
    this.intercept = (event) => this.take(event)
    this.element.addEventListener("turbo:before-frame-render", this.intercept)
  }

  disconnect() {
    this.element.removeEventListener("turbo:before-frame-render", this.intercept)
    this.settled()
  }

  take(event) {
    const from = this.element.getBoundingClientRect().height
    const render = event.detail.render

    event.detail.render = async (currentFrame, newFrame) => {
      await render(currentFrame, newFrame)
      this.fold(from)
    }
  }

  fold(from) {
    const to = this.element.getBoundingClientRect().height
    if (!this.element.animate || this.reducedMotion) return this.settled()
    if (Math.round(from) === Math.round(to)) return this.settled()

    this.animation?.cancel()
    this.element.classList.add("is-folding")
    // Written inline as well as animated: the animation is what moves, and this
    // is what holds if it is cancelled before it starts.
    this.element.style.height = `${from}px`
    this.animation = this.element.animate(
      { height: [ `${from}px`, `${to}px` ] },
      { duration: FOLD_MS, easing: "cubic-bezier(.22,.61,.36,1)" }
    )
    // A cancelled fold rejects, and whatever cancelled it is folding instead.
    this.animation.finished.then(() => this.settled(), () => {})
  }

  // Where every fold ends: no inline height, so the frame is free to resize
  // with the window again, and no finished animation holding one either.
  settled() {
    this.element.classList.remove("is-folding")
    this.element.style.height = ""
    this.animation?.cancel()
    this.animation = null
  }

  // The CSS animations answer this on their own; a scripted one has to ask.
  get reducedMotion() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
  }
}
