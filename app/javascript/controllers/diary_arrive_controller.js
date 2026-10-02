import { Controller } from "@hotwired/stimulus"

// Decides when the phone grid's arrival plays (SPEC §8.2 item 5).
//
// The rings come in with a ripple, row by row, and each draws its arc: that is
// the phone's answer to the desktop's squares rising. It has to play when the
// Diary *arrives* — opened cold, reached from another tab, come back to from a
// day — and not when a tap on a ring asks for the same page with a day
// selected, or a window is stepped, or the period dialog opens. Those are all
// whole-page visits to the Diary, so each one builds a new grid and a CSS
// animation plays for every element it draws. Tapping a day would have made the
// whole grid ripple and redraw under the finger.
//
// The server draws `is-arriving` on the grid, so a cold load plays from the
// very first paint; a script that added it would run after that paint and the
// rings would be seen, vanish and come in. This controller takes it away again
// when the grid is replacing another one. Only the page being left can say so:
// whatever replaces a grid is built in the same turn the old one goes, so a
// grid that disconnects says "a grid is arriving" until that turn is over. A
// visit that shows the cached page first and the fresh one after it is the same
// case and plays once, not twice.
let replacing = false

export default class extends Controller {
  connect() {
    this.element.classList.toggle("is-arriving", !replacing)
  }

  disconnect() {
    replacing = true
    setTimeout(() => { replacing = false })
  }

  // The page Turbo keeps for Back is stored without it, so what comes back from
  // the cache arrives the way anything else does, by connecting.
  forget() {
    this.element.classList.remove("is-arriving")
  }

  // The class is this controller's, and a morph rewrites a persisted element's
  // attributes from the server's HTML (SPEC §8.8). Left alone it would put
  // `is-arriving` back on a grid that had been told to keep still, and the
  // minute's refresh would play the arrival.
  keepClass(event) {
    if (event.target === this.element && event.detail.attributeName === "class") event.preventDefault()
  }
}
