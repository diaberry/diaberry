import { Controller } from "@hotwired/stimulus"

// The slide a day arrives on, granted by the diary as it hands over (SPEC §8.3).
//
// `view-rise` used to be a class in the day view's own HTML, and the browser
// replays a CSS animation every time it renders the element that carries it —
// so a reload of a day slid the whole page down and back, for nothing. Only the
// page being left can tell an arrival from a re-render, so the class comes from
// here: `turbo:before-render` is the last moment the diary is on screen and the
// first at which the day exists, and it does not fire on a reload or a cold
// load at all, which is the whole point. Nothing grants it from anywhere else,
// so stepping day to day and stepping between tabs stay still.
export default class extends Controller {
  // Once per stay on the diary. A visit to a day already in Turbo's cache
  // renders twice — the cached snapshot, then the fresh one — and the second
  // slide would be a page that is already sitting there moving again.
  grant(event) {
    if (this.granted) return

    const body = event.detail.newBody?.querySelector(".card__body.day")
    if (!body) return

    body.classList.add("view-rise")
    this.granted = true
  }
}
