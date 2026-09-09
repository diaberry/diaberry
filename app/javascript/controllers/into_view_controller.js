import { Controller } from "@hotwired/stimulus"

// Brings the thing that has just appeared onto the screen (SPEC §8.5).
//
// "Test what they told me" opens the experiment card under the note. The note
// is 🔒 and must never travel in a URL, so it cannot be a link and has to be a
// submit — and a submit's answer is a whole-page visit, which lands on the tabs
// with the card it just opened somewhere below the fold ("i cannot start
// creating experiment there").
//
// An anchor on the redirect does not work, and it is worth writing down why:
// a fragment is never sent to the server, and the Fetch API strips it from
// `response.url` — so Turbo, which follows the redirect through fetch, never
// learns there was one. Measured: the redirect carried `#experiment-form` and
// the browser arrived at a URL with no hash at all.
//
// Nothing happens if the element is already there to be read; where it is not,
// `scroll-margin-top` keeps what it came from in sight above it.
export default class extends Controller {
  // On the next frame, not on connect: Stimulus connects an element the moment
  // it is in the document, which is before the page it arrived with has been
  // laid out — and an element with no layout measures nothing at all, which
  // reads as "already on screen" and does nothing.
  connect() {
    requestAnimationFrame(() => this.reveal())
  }

  reveal() {
    const box = this.element.getBoundingClientRect()
    if (box.height === 0) return
    if (box.top >= 0 && box.bottom <= window.innerHeight) return

    this.element.scrollIntoView({
      block: "start",
      behavior: this.reducedMotion ? "auto" : "smooth"
    })
  }

  get reducedMotion() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
  }
}
