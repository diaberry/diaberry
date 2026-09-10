import { Controller } from "@hotwired/stimulus"
import { fold, unfold, reducedMotion } from "controllers/fold"

// If the swap a collapse was started for never arrives, put the panel back
// rather than leave one that says it is open showing nothing.
const GIVE_UP_MS = 1500

// A turbo frame with things inside it that open and shut: the Therapy sheet's
// sections (SPEC §8.11.2), the report builder's list (§8.7), and everything on
// Patterns — a claim's days, a run, the create card, the history (§8.4).
//
// All of them are server-rendered — the panel that is shut does not exist, or
// is `hidden` — so opening one used to be a whole-page visit and the reader was
// thrown back to the top of the page. Inside a frame nothing moves, and nothing
// animates either, because a frame swaps its children in one go.
//
// So each gesture animates the thing that is actually changing size:
//
//   Opening. The panel that arrived grows from nothing to its own height and
//   everything below it slides down. Folding the frame's own box instead holds
//   it open while the panel inside sits at its final place, which is a
//   screenful appearing at once inside a growing window.
//
//   Closing. The panel is gone by the time the swap lands, so this one starts
//   at the press: what is on its way out collapses first, and the swap is held
//   until it has.
//
//   Anything else the frame answers — a Therapy row opened for editing, a
//   switch flicked in the builder, a pattern ignored. Nothing arrived that
//   could grow, so the frame's own height is folded between the two, the way
//   the rail tile folds between its faces. Only upwards: a frame getting
//   shorter with nothing arriving has already re-laid its contents, so a fold
//   there is an empty white gap closing under them.
//
// **The markup says what is a panel and what shuts it**, because the server is
// what decides: `data-accordion-key` on a panel, `data-accordion-closes` on
// the press that shuts that key. Patterns needs it — four kinds of panel can
// be open there at once, where the Therapy sheet allows one — and it is how a
// swap tells a panel that arrived from one that was already open: a Therapy
// row opened inside the section already showing is the same key, and does not
// grow again.
export default class extends Controller {
  connect() {
    this.intercept = (event) => this.take(event)
    this.watchPress = (event) => this.mayClose(event)
    this.element.addEventListener("turbo:before-frame-render", this.intercept)
    this.element.addEventListener("click", this.watchPress)
  }

  disconnect() {
    this.element.removeEventListener("turbo:before-frame-render", this.intercept)
    this.element.removeEventListener("click", this.watchPress)
    this.settled()
  }

  // Turbo's own hook for taking the swap over. `turbo:frame-render` arrives a
  // few frames after the children have changed — too late: the new height has
  // already been painted. Running inside `render` puts the measurement before
  // the swap and the animation after it, in one task, where nothing can be
  // painted between them.
  take(event) {
    const before = this.keys()
    const from = this.element.getBoundingClientRect().height
    const render = event.detail.render

    event.detail.render = async (currentFrame, newFrame) => {
      // A panel on its way out finishes going before its replacement lands.
      await this.closing?.finished?.catch(() => {})
      await render(currentFrame, newFrame)

      // One panel arrived and nothing else did: that one grows. Two at once,
      // or none, is not an opening — it is a page that answered differently.
      const arrived = this.keys().filter((key) => !before.includes(key))
      if (arrived.length === 1) this.reveal(this.panel(arrived[0]))
      else this.foldFrame(from)
    }
  }

  // The press half of a close. The panel still exists at this point, which is
  // the whole reason this is here and not in the swap.
  mayClose(event) {
    const key = event.target.closest?.("[data-accordion-closes]")?.dataset?.accordionCloses
    const panel = key === undefined ? null : this.panel(key)
    const from = panel?.getBoundingClientRect().height
    if (!from || !panel.animate || reducedMotion()) return

    this.settled()
    this.folding = panel
    this.closing = this.animation = fold(panel, from, 0, { fill: "forwards" })
    this.giveUp = setTimeout(() => this.settled(), GIVE_UP_MS)
  }

  // Every panel that is open, by name and in the order they are drawn.
  keys() {
    return this.panels().map((panel) => panel.dataset.accordionKey)
  }

  panels() {
    return [ ...this.element.querySelectorAll("[data-accordion-key]:not([hidden])") ]
  }

  panel(key) {
    return this.panels().find((panel) => panel.dataset.accordionKey === key)
  }

  // The panel that has just arrived, growing from nothing. Its own height is
  // measured rather than assumed.
  reveal(panel) {
    const to = panel?.getBoundingClientRect().height
    if (!to || !panel.animate || reducedMotion()) return this.settled()

    this.settled()
    this.folding = panel
    this.animation = fold(panel, 0, to)
    this.animation.finished.then(() => this.settled(), () => {})
  }

  // The frame's own height, between what it was and what it is. Growing only:
  // see the note at the top about the white gap.
  foldFrame(from) {
    const to = this.element.getBoundingClientRect().height
    if (!this.element.animate || reducedMotion()) return this.settled()
    if (Math.round(to) <= Math.round(from)) return this.settled()

    this.settled()
    this.folding = this.element
    // Written inline as well as animated: the animation is what moves, and this
    // is what holds if it is cancelled before it starts.
    this.element.style.height = `${from}px`
    this.animation = fold(this.element, from, to)
    this.animation.finished.then(() => this.settled(), () => {})
  }

  // Where every animation ends, and where one interrupted halfway is put: no
  // inline height, no clipping, and nothing held open — or shut — by an
  // animation that has finished.
  settled() {
    clearTimeout(this.giveUp)
    this.animation?.cancel()
    this.animation = this.closing = null
    this.element.style.height = ""
    unfold(this.folding)
    this.folding = null
  }
}
