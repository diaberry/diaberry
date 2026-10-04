import { Controller } from "@hotwired/stimulus"

// Keeps the section you are on in sight in the tab strip.
//
// On a phone the strip is wider than the screen and scrolls sideways. Every tab
// is a page visit and every page draws its own strip, so the one that arrives
// starts again at the left: a finger that had scrolled across to Appointments or
// Reports landed on a page where that tab was cut off at the edge, and had to
// scroll across again.
//
// Only when it has to: a tab that is already whole and clear of the fade at the
// right is left where the page drew it, so Diary, Patterns and, on a phone wide
// enough, Therapy never move. Centring those slid Therapy across and left the
// last letter of Diary at the edge. A tab that is cut off or under the fade is
// centred, so the tabs either side are still there to tap; the browser holds a
// scroll to the strip's ends, which leaves Reports at the right edge. Instant,
// because this runs on every page and a strip that slides on each visit reads as
// a page that has not settled. A strip that fits has nowhere to go.
//
// A morph (the live refresh) patches the strip in place and keeps its scroll, so
// this does not run again and does not take a tab away from a finger.
// The width of `.tabs-fade`: text under it is partly covered.
const FADE = 64

export default class extends Controller {
  connect() {
    const strip = this.element
    const current = strip.querySelector("[aria-current]")
    if (!current || strip.scrollWidth <= strip.clientWidth) return

    const stripBox = strip.getBoundingClientRect()
    const box = current.getBoundingClientRect()
    const left = box.left - stripBox.left + strip.scrollLeft

    const seen = left >= strip.scrollLeft && left + box.width <= strip.scrollLeft + strip.clientWidth - FADE
    if (seen) return

    strip.scrollLeft = left + box.width / 2 - strip.clientWidth / 2
  }
}
