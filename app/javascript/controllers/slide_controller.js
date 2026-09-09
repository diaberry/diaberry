import { Controller } from "@hotwired/stimulus"

const SLIDE_MS = 240
const EASING = "cubic-bezier(.22,.61,.36,1)"
const RENDERS = [ "turbo:before-stream-render", "turbo:before-frame-render" ]

// Things that change place across a render, seen to travel (SPEC §8.5, §8.7).
//
// A turbo stream or a frame render replaces the elements it touches, so
// something that has moved arrives as a *new* element already in its new place:
// a question that went up the list simply appears higher, and a switch that was
// pressed is simply on. Neither reads as motion. This is FLIP — where each
// watched element was, where it now is, and one animation from the difference
// back to nothing.
//
// It sits on an element *outside* what the render replaces, and takes the
// render over the way the share panel's frame does (§8.10): the positions have
// to be read while the old elements are still on screen and applied while the
// new ones already are, with no paint in between. An earlier attempt animated
// from the arriving element's own `connect()`, and a paint slipped in before
// Stimulus got there — the switch reached its destination, snapped back, and
// travelled again (user report: "A__B_A_B").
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

    // Both events hand their render different arguments; neither is ours to
    // care about.
    event.detail.render = async (...args) => {
      await render(...args)
      this.play(before)
    }
  }

  places() {
    const map = new Map()
    for (const element of document.querySelectorAll(this.watchValue)) {
      if (!element.id) continue

      const box = element.getBoundingClientRect()
      map.set(element.id, [ box.left, box.top ])
    }
    return map
  }

  play(before) {
    for (const element of document.querySelectorAll(this.watchValue)) {
      const was = before.get(element.id)
      if (!was || !element.animate) continue
      // A response carries several streams, and only the first of them moves
      // anything: the later ones would otherwise measure a travel already
      // halfway done and start it again.
      if (element.getAnimations().some((one) => one.playState === "running")) continue

      const box = element.getBoundingClientRect()
      const [ dx, dy ] = [ was[0] - box.left, was[1] - box.top ]
      if (Math.abs(dx) < 1 && Math.abs(dy) < 1) continue

      // Composed with the transform the element already carries. Where the new
      // place *is* a transform — the switch's knob is `translateX(18px)` — a
      // plain FLIP would travel from nothing and land it 18px to the left.
      const held = new DOMMatrix(getComputedStyle(element).transform)
      element.animate(
        [ { transform: `translate(${held.m41 + dx}px, ${held.m42 + dy}px)` },
          { transform: `translate(${held.m41}px, ${held.m42}px)` } ],
        { duration: this.durationValue, easing: EASING }
      )
    }
  }
}
