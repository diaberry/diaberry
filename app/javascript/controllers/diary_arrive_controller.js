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
// The server draws `is-arriving`, so a cold load plays from the very first paint;
// a script that added it would run after that paint and the rings would be seen,
// vanish and come in. This controller takes it away again when the grid is
// replacing another one. Only the page being left can say so: whatever replaces
// a grid is built in the same turn the old one goes, so a grid that disconnects
// says "a grid is arriving" until that turn is over.
//
// One replacement is not a tap. Turbo draws the page it has stored for an address
// at once and the real one when it arrives, so a page it already holds is drawn
// twice and the second replaces the first. Taking the class away from the second
// would cut the ripple off a few frames in and snap the rings to their ends, and
// leaving it on would play the whole thing again from nothing. So the second
// carries on from where the first had got to: it keeps the class and puts every
// animation as far along as the first one's was.
const LONGEST = 1500

let replacing = false
let began = null

export default class extends Controller {
  connect() {
    const preview = document.documentElement.hasAttribute("data-turbo-preview")
    const elapsed = began === null ? null : performance.now() - began
    const carrying = replacing && !preview && elapsed !== null && elapsed < LONGEST
    const arriving = carrying || !replacing

    this.element.classList.toggle("is-arriving", arriving)
    if (carrying) this.catchUp(elapsed)
    began = arriving && preview ? performance.now() : null
  }

  disconnect() {
    replacing = true
    setTimeout(() => { replacing = false })
  }

  // The animations are new, since the elements are, and the page that was on
  // screen has been playing its own for however long the answer took to arrive.
  catchUp(elapsed) {
    this.element.getAnimations({ subtree: true }).forEach((animation) => { animation.currentTime = elapsed })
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
