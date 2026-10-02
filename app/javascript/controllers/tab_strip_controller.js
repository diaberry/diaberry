import { Controller } from "@hotwired/stimulus"

// Keeps the section you are on in sight in the tab strip.
//
// On a phone the strip is wider than the screen and scrolls sideways. Every tab
// is a page visit and every page draws its own strip, so the one that arrives
// starts again at the left: a finger that had scrolled across to Appointments or
// Reports landed on a page where that tab was cut off at the edge, and had to
// scroll across again.
//
// Centred, so the tabs either side are still there to tap; the browser holds a
// scroll to the strip's ends, which leaves Diary and Patterns where they were.
// Instant, because this runs on every page and a strip that slides on each visit
// reads as a page that has not settled. A strip that fits has nowhere to go.
//
// A morph (the live refresh) patches the strip in place and keeps its scroll, so
// this does not run again and does not take a tab away from a finger.
export default class extends Controller {
  connect() {
    const strip = this.element
    const current = strip.querySelector("[aria-current]")
    if (!current || strip.scrollWidth <= strip.clientWidth) return

    const stripBox = strip.getBoundingClientRect()
    const box = current.getBoundingClientRect()
    const middle = box.left - stripBox.left + strip.scrollLeft + box.width / 2

    strip.scrollLeft = middle - strip.clientWidth / 2
  }
}
