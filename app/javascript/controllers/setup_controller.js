import { Controller } from "@hotwired/stimulus"
import { reducedMotion } from "controllers/fold"

// One day lands every REVEAL_MS, newest first.
const REVEAL_MS = 160
// After the last day has landed, how long it is left alone before the berry.
const SETTLE_MS = 1100
// From the berry's pop to the Diary: long enough to be seen and to read
// "Your Diaberry is ready."
const WALK_IN_MS = 2800
// With less motion asked for there is no pop, but the sentence is still read.
const CALM_HOLD_MS = 1500
// A person is never held on this screen longer than this after the door has
// opened, whatever an animation or this file's own logic did.
const FAILSAFE_MS = 12000

// A tile is shown once it has something to say: a day that has data, or one
// the walk reached and found empty. `waiting` and `out` are never revealed.
const SHOWN_STATES = [ "filled", "empty" ]

// The setup screen's choreography (SPEC §8.1, §8.12). The server says what is
// true of each day and of the sentence; this says how it appears over time.
//
//   Reveal.   Days that have arrived since the last look land one at a time,
//             newest first, by gaining `is-in` (CSS does the fade).
//   Morph.    The frame is morphed every three seconds from HTML that does not
//             know what has been shown, and a morph strips a class the browser
//             added. So the render is wrapped (the same hook the accordion
//             uses) and the incoming tiles are given `is-in` first.
//   Ending.   The door is open, every day has landed: a pause, then the berry
//             celebrates, the words change to "Your Diaberry is ready.", and the
//             Diary opens.
//
// It only reads data attributes and never fetches. The poll is the frame's own
// and stops itself once the door is open (`data-poll-stop`).
//
// Lives on `.onboard__inner`, outside the frame, so it can see the berry.
export default class extends Controller {
  static values = { diaryUrl: String }

  connect() {
    this.shown = new Set()
    this.queue = []
    this.timers = new Set()
    this.ticker = null
    this.opened = false
    this.ending = false
    this.celebrating = false
    this.leaving = false

    this.intercept = (event) => this.take(event)
    this.arrived = () => this.sync()
    this.element.addEventListener("turbo:before-frame-render", this.intercept)
    this.element.addEventListener("turbo:frame-render", this.arrived)

    // The frame may already hold what it is going to hold.
    this.sync()
  }

  disconnect() {
    this.element.removeEventListener("turbo:before-frame-render", this.intercept)
    this.element.removeEventListener("turbo:frame-render", this.arrived)
    this.timers.forEach((id) => clearTimeout(id))
    this.timers.clear()
    if (this.ticker) clearInterval(this.ticker)
    this.ticker = null
  }

  // ---- keeping what was shown across a morph --------------------------------

  take(event) {
    // The ending's words were put in by hand. The poll has stopped, but one
    // answer may still be on its way, and it must not put the old words back.
    if (this.celebrating) {
      event.detail.render = () => {}
      return
    }

    const render = event.detail.render
    event.detail.render = (current, next) => {
      this.keep(current, next)
      return render(current, next)
    }
  }

  keep(current, next) {
    next.querySelectorAll(".setup-tile[data-day]").forEach((tile) => {
      const day = tile.dataset.day
      if (!this.shown.has(day)) return

      if (SHOWN_STATES.includes(tile.dataset.state)) tile.classList.add("is-in")
      else this.shown.delete(day)
    })

    // A line the screen already says is the same node and must not fade in
    // again; a morph would otherwise take the class that says so away.
    next.querySelectorAll(".setup__title, .setup__sub").forEach((line) => {
      if (line.id && current.querySelector(`#${CSS.escape(line.id)}`)) line.classList.add("is-steady")
    })
  }

  // ---- what the frame says now ---------------------------------------------

  sync() {
    const root = this.element.querySelector(".setup")
    if (!root) return

    this.arrive(root)
    this.watchDoor(root)
    this.consider(root)
  }

  // Newest first, across everything waiting to be shown.
  arrive(root) {
    const fresh = Array.from(root.querySelectorAll(".setup-tile[data-day]"))
      .filter((tile) => SHOWN_STATES.includes(tile.dataset.state))
      .map((tile) => tile.dataset.day)
      .filter((day) => !this.shown.has(day) && !this.queue.includes(day))
    if (!fresh.length) return

    this.queue = [ ...this.queue, ...fresh ].sort().reverse()
    if (reducedMotion()) this.flush()
    else this.pump()
  }

  pump() {
    if (!this.ticker) this.ticker = setInterval(() => this.step(), REVEAL_MS)
  }

  step() {
    if (this.queue.length) return this.reveal(this.queue.shift())

    clearInterval(this.ticker)
    this.ticker = null
    this.consider()
  }

  flush() {
    while (this.queue.length) this.reveal(this.queue.shift())
  }

  reveal(day) {
    const tile = this.element.querySelector(`.setup-tile[data-day="${day}"]`)
    if (!tile || !SHOWN_STATES.includes(tile.dataset.state)) return

    tile.classList.add("is-in")
    this.shown.add(day)
  }

  // ---- the door -------------------------------------------------------------

  // The safety nets. A tab nobody is looking at has nobody to celebrate for,
  // and nothing here may hold a person: whatever happens below, the Diary
  // opens a fixed time after the door did.
  watchDoor(root) {
    if (this.opened || root.dataset.setupEnter !== "true") return

    this.opened = true
    if (document.hidden) return this.leave()

    this.later(FAILSAFE_MS, () => this.leave())
  }

  // Once the door is open and the last day has landed.
  consider(root = this.element.querySelector(".setup")) {
    if (!root || root.dataset.setupEnter !== "true") return
    if (this.ending || this.queue.length || this.ticker) return

    this.ending = true
    if (reducedMotion()) this.celebrate()
    else this.later(SETTLE_MS, () => this.celebrate())
  }

  celebrate() {
    if (this.leaving) return

    const root = this.element.querySelector(".setup")
    this.celebrating = true

    const berry = this.element.querySelector(".berry-mark--setup")
    if (berry && !reducedMotion()) berry.classList.add("is-celebrating")
    if (root) this.say(root)

    this.later(reducedMotion() ? CALM_HOLD_MS : WALK_IN_MS, () => this.leave())
  }

  // The two lines change by fading, never by sliding.
  say(root) {
    const title = this.element.querySelector(".setup__title")
    const sub = this.element.querySelector(".setup__sub")
    const words = root.dataset.setupEndingTitle
    if (!title || !words) return

    const more = root.dataset.setupEndingSub

    title.id = "setup-title-ready"
    // Said alone, the ending takes two short lines, "Your Diaberry / is ready.";
    // with a sentence under it, it stays on one so the two read together.
    title.classList.toggle("is-ready", !more)
    title.querySelector(".setup__tt").textContent = words
    this.fade(title)

    if (!sub) return
    sub.id = "setup-sub-ready"
    sub.textContent = more || ""
    sub.hidden = !more
    if (more) this.fade(sub)
  }

  // Restart the CSS fade by taking the rule that stops it away again.
  fade(line) {
    line.classList.add("is-steady")
    void line.offsetWidth
    line.classList.remove("is-steady")
  }

  leave() {
    if (this.leaving) return

    this.leaving = true
    this.disconnect()

    const url = this.diaryUrlValue || "/"
    if (window.Turbo) window.Turbo.visit(url, { action: "replace" })
    else window.location.replace(url)
  }

  later(ms, fn) {
    const id = setTimeout(() => {
      this.timers.delete(id)
      fn()
    }, ms)
    this.timers.add(id)
    return id
  }
}
