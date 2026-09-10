import { Controller } from "@hotwired/stimulus"

// --dur-slow, the same fold the rail tile and the share panel use. A number
// here because an animation cannot read a custom property.
const FOLD_MS = 280
const EASING = "cubic-bezier(.22,.61,.36,1)"
// If the swap a collapse was started for never arrives, put the section back
// rather than leave one that says it is open showing nothing.
const GIVE_UP_MS = 1500

// The Therapy sheet, which opens and closes without moving the page
// (SPEC §8.11.2).
//
// The sheet is server-rendered: only the open section's rows exist, so opening
// one used to be a whole-page visit and the reader was thrown back to the tabs
// ("it all jumps content up"). Inside a turbo frame nothing moves — and nothing
// animates either, because a frame swaps its children in one go.
//
// So the three gestures are animated here, and each one animates the thing that
// is actually changing size:
//
//   Opening. The rows that arrived grow from nothing to their own height and
//   everything below slides down. Folding the frame instead would hold the box
//   while the rows inside it were laid out at their final positions — which is
//   a screenful of rows appearing at once inside a growing window.
//
//   Closing. The rows are gone by the time the swap lands, so this one starts
//   at the press instead: the body that is on its way out collapses first, and
//   the swap is held until it has. Everything below it rises as it goes.
//
//   Anything else — a row opened for editing, a group folded away. Nothing
//   arrived that could grow, so the frame's own height is folded between the
//   two, the way the rail tile folds between its faces. Only upwards: a frame
//   getting shorter with nothing arriving has already re-laid its contents, so
//   a fold there is an empty white gap closing under them.
//
// Switching straight from one section to another is deliberately not two
// animations in a row. Half a second to answer a tap is worse than the section
// above simply being gone.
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
    const before = this.openSection()
    const from = this.element.getBoundingClientRect().height
    const render = event.detail.render

    event.detail.render = async (currentFrame, newFrame) => {
      // A section on its way out finishes going before its replacement lands.
      await this.closing?.finished?.catch(() => {})
      await render(currentFrame, newFrame)
      const opened = this.openSection()

      if (opened && opened !== before) this.reveal()
      else this.fold(from)
    }
  }

  // The press half of a close. The rows still exist at this point, which is the
  // whole reason this is here and not in the swap.
  mayClose(event) {
    const section = event.target.closest?.(".th-section__head")?.closest(".th-section")
    if (!section?.classList.contains("is-open")) return

    const body = section.querySelector(".th-section__body")
    const from = body?.getBoundingClientRect().height
    if (!from || !body.animate || this.reducedMotion) return

    this.settled()
    this.hold(body)
    this.closing = this.animation = body.animate(
      this.between(body, from, 0),
      { duration: FOLD_MS, easing: EASING, fill: "forwards" }
    )
    this.giveUp = setTimeout(() => this.settled(), GIVE_UP_MS)
  }

  // Which section is open, by the key the server puts on it. Null when the
  // sheet is shut.
  openSection() {
    return this.element.querySelector(".th-section.is-open")?.dataset?.section ?? null
  }

  // The rows that have just arrived, growing from nothing. Their own height is
  // measured rather than assumed.
  reveal() {
    const body = this.element.querySelector(".th-section.is-open .th-section__body")
    if (!body || !body.animate || this.reducedMotion) return this.settled()

    const to = body.getBoundingClientRect().height
    if (to === 0) return this.settled()

    this.settled()
    this.hold(body)
    this.animation = body.animate(
      this.between(body, 0, to),
      { duration: FOLD_MS, easing: EASING }
    )
    this.animation.finished.then(() => this.settled(), () => {})
  }

  // The frame's own height, between what it was and what it is. Growing only:
  // see the note at the top about the white gap.
  fold(from) {
    const to = this.element.getBoundingClientRect().height
    if (!this.element.animate || this.reducedMotion) return this.settled()
    if (Math.round(to) <= Math.round(from)) return this.settled()

    this.settled()
    this.element.classList.add("is-folding")
    // Written inline as well as animated: the animation is what moves, and this
    // is what holds if it is cancelled before it starts.
    this.element.style.height = `${from}px`
    this.animation = this.element.animate(
      { height: [ `${from}px`, `${to}px` ] },
      { duration: FOLD_MS, easing: EASING }
    )
    this.animation.finished.then(() => this.settled(), () => {})
  }

  // Height alone stops 34px short of nothing: boxes here are `border-box`, so a
  // height of zero still leaves the section's own padding, and the last third
  // of an inch closes in one frame. The padding travels with it, read off the
  // element rather than written down twice.
  between(body, from, to) {
    const style = getComputedStyle(body)
    const ends = (value) => [ from === 0 ? "0px" : value, to === 0 ? "0px" : value ]

    return {
      height: [ `${from}px`, `${to}px` ],
      paddingTop: ends(style.paddingTop),
      paddingBottom: ends(style.paddingBottom)
    }
  }

  // Clipped by the height it is passing through, and its rows pinned at their
  // own size while it does: a flex column told to be nothing tall squashes what
  // is inside it, which turns a reveal into forty rows being crushed.
  hold(body) {
    body.classList.add("is-revealing")
    this.revealing = body
  }

  // Where every animation ends, and where one interrupted halfway is put: no
  // inline height, no clipping, and nothing held open — or shut — by an
  // animation that has finished.
  settled() {
    clearTimeout(this.giveUp)
    this.animation?.cancel()
    this.animation = this.closing = null
    this.element.classList.remove("is-folding")
    this.element.style.height = ""
    this.revealing?.classList?.remove("is-revealing")
    this.revealing = null
  }

  // The CSS animations answer this on their own; a scripted one has to ask.
  get reducedMotion() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
  }
}
