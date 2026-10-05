import { Controller } from "@hotwired/stimulus"

// Swiping a page sideways to step it (SPEC §8.2 item 1, §8.3): the diary to the
// window before or after, a day to the day before or after. A finger only; a
// mouse has the ‹ › buttons.
//
// This steps nothing itself. The ‹ and › in the header are real links, drawn by
// the server with the limits already in them (no later than today, nothing
// before the first day with readings, the window's own length), and a swipe
// that is long or quick enough presses the one on its side. No link on that
// side means there is nowhere to go: the page stretches a little and comes
// back. This never fetches.
//
// A flick, not a drag: the page nudges with the finger, against a resistance,
// and a short swipe or a quick flick is enough. Nothing is waiting under the
// page to be dragged into view, so carrying the page across the screen would
// promise something that is not there. Let go and the page settles back where
// it was, dimmed, and stays on screen until the next one has arrived, which
// then slides in from the side the finger moved away from. The page it
// steps to is not already sitting out of sight, so it loads when the finger
// lets go, and what is on screen in the meantime is the page you were reading,
// never an empty one; a page Turbo has cached comes up at once.
//
// What it leaves alone:
// - the outer EDGE_PX on either side, which the phone keeps for its own Back;
// - a drag that starts out vertical, which is the page scrolling;
// - the charts, which read the minute under a sideways finger (`day-phone`,
//   `chart-scrub`), the tab strip, which scrolls sideways, and a dialog;
// - the whole page while the diary's tagging pen is open, whose drag across
//   days is its own.
const EDGE_PX = 24
// How far a finger has to travel before it is a swipe or a scroll, and how much
// further sideways than up it has to have gone to be a swipe.
const SLOP_PX = 10
const HORIZONTAL = 1.6
// A swipe steps when the finger has travelled this far, relaxed, or this far
// and quick. A thumb's easy swipe is about 100px in a third of a second.
const COMMIT_PX = 56
const FLICK_PX_PER_MS = 0.3
const FLICK_MIN_PX = 26
// The most the page moves with the finger, and the most one with nowhere to go
// will give.
const NUDGE_PX = 44
const STRETCH_PX = 20
// How much the page dims by the time the finger has gone far enough.
const DIM = 0.25
const SETTLE_MS = 220
// How bright the page you are leaving stays while the next one loads, and the
// one that arrives starts from.
const WAITING_OPACITY = 0.55
const ENTER_MS = 240
const ENTER_PX = 40
// A step whose answer never comes puts the page back after this long.
const GIVE_UP_MS = 4000
const STALE_MS = 6000
const EASING = "cubic-bezier(.22,.61,.36,1)"
const OWN_DRAG = ".day-phone__stack, .day-charts__stack, .tabs-wrap, dialog, input, select, textarea, [data-swipe-ignore]"

// Which way the page now drawing should come in from. Module state, because the
// controller that set it goes with the page it was on: the same way
// `diary-arrive` carries its ripple across a render.
let arrival = null
let unclip = null

// The shell clips the page's sides while it is moving, so a page slid off the
// edge does not leave the browser able to scroll sideways to find it.
function hold(ms) {
  const shell = document.querySelector(".shell")
  shell?.classList.add("is-swiping")
  clearTimeout(unclip)
  if (ms !== Infinity) unclip = setTimeout(() => shell?.classList.remove("is-swiping"), ms)
}

export default class extends Controller {
  connect() {
    this.gesture = null
    this.committed = false
    this.swallowUntil = 0
    // The click a browser sends when a drag ends on the element it began on.
    this.swallow = (event) => {
      if (performance.now() >= this.swallowUntil) return
      event.preventDefault()
      event.stopPropagation()
    }
    this.element.addEventListener("click", this.swallow, true)
    this.arrive()
  }

  disconnect() {
    this.element.removeEventListener("click", this.swallow, true)
    clearTimeout(this.giveUp)
  }

  // ---- the gesture --------------------------------------------------------

  down(event) {
    if (event.pointerType !== "touch") return
    // A second finger is a pinch.
    if (!event.isPrimary) return this.abort()
    if (this.committed || this.painting || event.target.closest(OWN_DRAG)) return
    if (event.clientX < EDGE_PX || event.clientX > window.innerWidth - EDGE_PX) return

    this.gesture = {
      id: event.pointerId, originX: event.clientX, x: event.clientX, y: event.clientY,
      lastX: event.clientX, lastT: event.timeStamp, vx: 0, dx: 0, dragging: false
    }
  }

  move(event) {
    const g = this.gesture
    if (!g || event.pointerId !== g.id) return

    if (!g.dragging) {
      // Not yet a swipe: far enough, and sideways enough. A drag that goes up
      // is the browser's to scroll with, and it cancels the pointer.
      const [ dx, dy ] = [ event.clientX - g.x, event.clientY - g.y ]
      if (Math.abs(dx) < SLOP_PX || Math.abs(dx) < Math.abs(dy) * HORIZONTAL) return

      // The page starts from the finger's place now, not from where it landed,
      // so it does not jump by the slop.
      g.dragging = true
      g.x = event.clientX
      g.lastX = event.clientX
      g.lastT = event.timeStamp
      this.begin()
      return
    }

    const dt = event.timeStamp - g.lastT
    if (dt > 0) g.vx = 0.6 * ((event.clientX - g.lastX) / dt) + 0.4 * g.vx
    g.lastX = event.clientX
    g.lastT = event.timeStamp
    g.dx = event.clientX - g.x
    this.follow(g.dx)
  }

  up(event) {
    const g = this.gesture
    if (!g || event.pointerId !== g.id) return
    this.gesture = null
    if (!g.dragging) return

    this.swallowUntil = performance.now() + 400
    // Judged from where the finger first landed, not from where the page took
    // it up.
    const travelled = g.lastX - g.originX
    const link = travelled > 0 ? this.before : this.after
    const far = Math.abs(travelled) > COMMIT_PX
    const flick = Math.abs(g.vx) > FLICK_PX_PER_MS && Math.abs(travelled) > FLICK_MIN_PX &&
                  Math.sign(g.vx) === Math.sign(travelled)

    if (link && (far || flick)) this.commit(link, travelled)
    else this.settle()
  }

  // The browser took the gesture, to scroll or for its own Back.
  cancel(event) {
    if (this.gesture && event.pointerId === this.gesture.id) this.abort()
  }

  abort() {
    const g = this.gesture
    this.gesture = null
    if (g?.dragging) this.settle()
  }

  // ---- the page moving ----------------------------------------------------

  begin() {
    this.before = this.step("prev")
    this.after = this.step("next")
    hold(Infinity)
  }

  // Against a resistance that grows, so the page gives the way a nudge does and
  // never goes far. A side with nowhere to go gives less.
  follow(dx) {
    const open = !!(dx > 0 ? this.before : this.after)
    const most = open ? NUDGE_PX : STRETCH_PX
    const offset = Math.sign(dx) * most * (1 - Math.exp(-Math.abs(dx) / (2 * most)))
    const fade = open ? Math.min(Math.abs(dx) / COMMIT_PX, 1) * DIM : 0

    for (const slide of this.slides) {
      slide.style.transform = `translate3d(${offset}px,0,0)`
      slide.style.opacity = String(1 - fade)
    }
  }

  commit(link, dx) {
    this.committed = true
    arrival = { direction: dx < 0 ? 1 : -1, at: performance.now(), began: null }
    this.giveUp = setTimeout(() => this.settle(), GIVE_UP_MS)

    for (const slide of this.slides) {
      const from = this.drawn(slide)
      this.clear(slide)
      if (this.reducedMotion) continue
      // Held there until the next page replaces this one.
      slide.animate([ from, { transform: "none", opacity: WAITING_OPACITY } ],
        { duration: SETTLE_MS, easing: EASING, fill: "forwards" })
    }
    hold(SETTLE_MS + 40)
    link.click()
  }

  // Back to where it was: a short drag, a page with nowhere to go, or a step
  // that never arrived.
  settle() {
    clearTimeout(this.giveUp)
    this.committed = false
    arrival = null

    for (const slide of this.slides) {
      const from = this.drawn(slide)
      this.clear(slide)
      if (this.reducedMotion) continue
      slide.animate([ from, { transform: "none", opacity: 1 } ], { duration: SETTLE_MS, easing: EASING })
    }
    hold(this.reducedMotion ? 0 : SETTLE_MS + 40)
  }

  // The next page coming in from the side the finger moved away from. A page
  // Turbo has cached is drawn first and the fresh one replaces it, so the second
  // draw carries on from how far the first had got (`diary-arrive` does the
  // same with its ripple).
  arrive() {
    if (!arrival) return
    const now = performance.now()
    if (now - arrival.at > STALE_MS) return this.forgetArrival()

    arrival.began ??= now
    const elapsed = now - arrival.began
    if (elapsed >= ENTER_MS || this.reducedMotion) return this.forgetArrival()

    for (const slide of this.slides) {
      const entering = slide.animate([
        { transform: `translate3d(${arrival.direction * ENTER_PX}px,0,0)`, opacity: WAITING_OPACITY },
        { transform: "none", opacity: 1 }
      ], { duration: ENTER_MS, easing: EASING })
      entering.currentTime = elapsed
    }
    hold(ENTER_MS - elapsed + 40)
  }

  forgetArrival() {
    arrival = null
  }

  // The page Turbo keeps for Back is stored as it stands, and a shell clipped
  // for a swipe would come back that way.
  reset() {
    document.querySelector(".shell")?.classList.remove("is-swiping")
  }

  // ---- small things -------------------------------------------------------

  // What moves: the card's body, so the tabs stay put, and the rail beside it.
  get slides() {
    return [ ...this.element.querySelectorAll(":scope > .card > .card__body, :scope > .rail") ]
  }

  // The tray that tags a run of days by dragging across them.
  get painting() {
    return !!this.element.querySelector('[data-tag-paint-target="pen"][aria-pressed="true"]')
  }

  get reducedMotion() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
  }

  // The header's ‹ and ›, on the diary and on a day. The one on a side where
  // there is nowhere to go is not a link.
  step(rel) {
    return document.querySelector(`a.period__step[rel="${rel}"]`)
  }

  // Where an element is this instant, whether a drag or an animation put it
  // there.
  drawn(element) {
    const style = getComputedStyle(element)
    return { transform: style.transform, opacity: style.opacity }
  }

  clear(element) {
    element.getAnimations().forEach((animation) => animation.cancel())
    element.style.transform = ""
    element.style.opacity = ""
  }
}
