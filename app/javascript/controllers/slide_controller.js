import { Controller } from "@hotwired/stimulus"

const SLIDE_MS = 240
const EASING = "cubic-bezier(.22,.61,.36,1)"
const RENDERS = [ "turbo:before-stream-render", "turbo:before-frame-render" ]
const GIVE_UP_MS = 2000
// Further than any of these ever legitimately travels: a question row moves a
// row's height.
const FAR = 200

// Things that change place across a render, seen to travel (SPEC §8.5).
//
// A turbo stream or a frame render replaces the elements it touches, so
// something that has moved arrives as a *new* element already in its new place:
// a question that went up the list simply appears higher, which does not read
// as motion at all. This is FLIP — where each watched element was, where it now
// is, and one animation from the difference back to nothing.
//
// The report builder's switches were the other user of this and are not any
// more (§8.7): three attempts to carry their travel across a frame render each
// measured clean here and doubled back on the maintainer's machine, and a switch that
// lands where it should beats one that sometimes goes A to B to A to B. They
// change state instantly now. What that chase did leave behind is the two
// guards below, both of which are real.
//
// It sits on an element *outside* what the render replaces. The positions have
// to be read while the old elements are still on screen and applied while the
// new ones already are, **with no paint in between**. Measured with a repaint
// allowed through, the artefact that produces is unmistakable:
//
//   2 2 2 2 2 20 20 5.4 8.6 11.3 13.5 … 20
//             └B ┘  └─ and off it goes from A ─┘
//
// So the travel is started from a **mutation observer**, whose callback is a
// microtask: it runs after the swap and before the browser can paint, which is
// the only moment that guarantees the new element is never seen at its
// destination. Awaiting the render — Turbo's own render awaits a repaint in
// places — is later than that, and stays only as the backstop for anything
// that arrives after the first batch. Nothing animates twice: `play` skips
// whatever is already moving.
//
// Elements are matched by `id`, and anything that did not move measures zero
// and is left alone — so ticking a question off or editing one animates
// nothing.
export default class extends Controller {
  static values = { watch: String, duration: { type: Number, default: SLIDE_MS } }

  connect() {
    this.intercept = (event) => this.take(event)
    for (const name of RENDERS) document.addEventListener(name, this.intercept)
  }

  disconnect() {
    for (const name of RENDERS) document.removeEventListener(name, this.intercept)
  }

  take(event) {
    const before = this.places()
    const render = event.detail.render

    // It watches until something it cares about actually moves: a render puts
    // other things in and takes them out — Turbo's own progress bar, for one —
    // and the first of those must not use up the one chance to look.
    const watcher = new MutationObserver(() => {
      if (this.play(before) > 0) watcher.disconnect()
    })
    watcher.observe(document.body, { childList: true, subtree: true })
    // Never left watching: a render that is abandoned never comes back to say so.
    setTimeout(() => watcher.disconnect(), GIVE_UP_MS)

    event.detail.render = async (...args) => {
      await render(...args)
      watcher.disconnect()
      this.play(before)
    }
  }

  // Only things that are actually on the page. An element inside a `hidden`
  // block measures nothing at all, and nothing is not a position: taken as one,
  // the report builder's six switches were remembered at 0,0 while the list was
  // shut, and every one of them flew in from six hundred pixels to the left
  // when it opened — "the toggles are all green and then 1 sec later the toggle
  // appears". Worse, a switch pressed while that was still going was skipped as
  // already-moving and then yanked back by it.
  places() {
    const map = new Map()
    for (const element of document.querySelectorAll(this.watchValue)) {
      if (!element.id) continue

      const box = element.getBoundingClientRect()
      if (box.width === 0 && box.height === 0) continue

      map.set(element.id, [ box.left, box.top ])
    }
    return map
  }

  // Returns how many elements it set moving, which is how the observer knows
  // whether this was the change it was waiting for.
  play(before) {
    let moved = 0

    for (const element of document.querySelectorAll(this.watchValue)) {
      const was = before.get(element.id)
      if (!was || !element.animate) continue
      // A response carries several streams, and only the first of them moves
      // anything: the later ones would otherwise measure a travel already
      // halfway done and start it again.
      if (element.getAnimations().some((one) => one.playState === "running")) continue

      const box = element.getBoundingClientRect()
      if (box.width === 0 && box.height === 0) continue

      const [ dx, dy ] = [ was[0] - box.left, was[1] - box.top ]
      if (Math.abs(dx) < 1 && Math.abs(dy) < 1) continue
      // A travel is a nudge, not a flight across the page. Anything this far
      // means the two measurements are not of the same thing in the same
      // state, and moving it would be worse than leaving it.
      if (Math.abs(dx) > FAR || Math.abs(dy) > FAR) continue

      // Composed with the transform the element already carries, whole. Where
      // the new place *is* a transform — the switch's knob is
      // `translateX(18px)` — a plain FLIP travels from nothing and lands it
      // 18px to the left; and writing only a translation would drop the
      // knob's squeeze along with it. The offset is applied in the parent's
      // space, which is where the two rectangles were measured.
      const held = new DOMMatrix(getComputedStyle(element).transform)
      const from = new DOMMatrix().translate(dx, dy).multiply(held)

      element.animate(
        [ { transform: from.toString() }, { transform: held.toString() } ],
        { duration: this.durationValue, easing: EASING }
      )
      moved += 1
    }

    return moved
  }
}
