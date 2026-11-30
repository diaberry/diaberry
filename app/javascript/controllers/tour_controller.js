import { Controller } from "@hotwired/stimulus"

// The onboarding tour (SPEC §8.13). Every word it shows is drawn by the server
// and shown or hidden from here; this holds no sentences, reads what it needs
// from the markup and never fetches. The one thing the tour saves goes by a form
// Turbo submits, and the screens it plays on are a frame asking for a saved page.
//
// What it does: the welcome card's "Let's start", the intro, a step at a time on
// a saved screen, the lock while a step plays and the unlock after it, the ✕ that
// asks first, and the closing screen. Whatever ends the tour for good — leaving,
// the closing screen's button, "I already know how it works" — is a form, so it
// needs nothing from here.
//
// Desktop only (SPEC §7.5): the server leaves the whole thing out for a phone
// and the stylesheet hides it under 860px and on a touch screen. This is the
// third layer, for anything that ever starts a tour from a screen the other two
// let through, and for a window that shrinks while one plays. A laptop with a
// touch screen reports a fine primary pointer and keeps it; an iPad does not.
const DESKTOP = "(min-width: 860px) and (pointer: fine)"

// The design's own timings: the two intro lines, one at a time, and how long a
// step that plays nothing keeps the screen locked before it hands it over. A
// step that does play something unlocks when it has finished; the long one is
// what makes sure a step never leaves the page locked (SPEC §8.13).
const INTRO_MS = 4600
const SETTLE_MS = 1500
const GIVE_UP_MS = 150000
const NUDGE_MS = 1800
const ASIDE_MS = 2600

export default class extends Controller {
  static targets = ["welcome", "frame", "stage", "shield", "cue", "badge", "aside", "intro", "done", "step"]

  connect() {
    this.phase = "welcome"
    this.index = null
    this.asking = false
    this.nudged = false
    this.timers = new Map()
    this.covered = []
    this.leaving = false

    this.loaded = () => this.#installGuards()
    this.stageTarget.addEventListener("load", this.loaded)
    this.shrunk = (event) => { if (!event.matches) this.#reset() }
    this.screen = window.matchMedia(DESKTOP)
    this.screen.addEventListener("change", this.shrunk)
  }

  disconnect() {
    this.stageTarget.removeEventListener("load", this.loaded)
    this.screen.removeEventListener("change", this.shrunk)
    this.#reset()
  }

  get desktop() {
    return this.screen.matches
  }

  // ---- the way in --------------------------------------------------------------------------

  // "Let's start": two lines on a plain screen, one at a time, while the first
  // screen loads behind them.
  start(event) {
    event?.preventDefault()
    if (!this.desktop || this.phase !== "welcome") return

    this.welcomeTarget.hidden = true
    this.#coverThePage()
    this.phase = "intro"
    this.introTarget.hidden = false
    this.preloaded = this.stepTargets[0]
    this.#load(this.preloaded)
    this.#after("intro", INTRO_MS, () => this.#go(0))
  }

  // Any "Restart the tour" on the page, wherever it sits: they are outside this
  // element, and the document is the one place they all reach. Brings the card
  // back and puts the keyboard on its first button, since someone who asked for
  // it should not have to look for it.
  pressed(event) {
    if (!event.target.closest("[data-tour-restart]")) return
    event.preventDefault()
    if (!this.desktop || !this.hasWelcomeTarget) return

    this.welcomeTarget.hidden = false
    this.welcomeTarget.querySelector("button")?.focus()
  }

  // ---- the steps ---------------------------------------------------------------------------

  next() {
    this.index + 1 < this.stepTargets.length ? this.#go(this.index + 1) : this.#finish()
  }

  back() {
    if (this.index > 0) this.#go(this.index - 1)
  }

  // The ✕. It asks first, so nobody ends the tour by accident, and the question
  // stands in for the card without stopping what the screen is doing.
  ask() {
    this.asking = true
    this.#show()
    this.#cardNow()?.querySelector("[data-action~='tour#keepGoing']")?.focus()
  }

  keepGoing() {
    this.asking = false
    this.#show()
    this.#cardNow()?.querySelector("[data-action~='tour#ask']")?.focus()
  }

  // A click on the shield while a step plays: the card gives a nudge and says why.
  nudge() {
    this.nudged = true
    this.#show()
    this.#bump(this.#cardNow())
    this.#after("nudge", NUDGE_MS, () => {
      this.nudged = false
      this.#show()
    })
  }

  // ---- what the host does to the page ------------------------------------------------------

  // Back and forward end a tour quietly and bring the popup back, because the
  // screen under a tour that has been walked away from is not the one it began
  // on. The page refreshing itself (a Turbo visit to the address it is already
  // at, replacing it) is not walking away.
  visited(event) {
    if (this.phase === "welcome" || this.leaving) return
    const { url, action } = event.detail
    if (action === "replace" && url === window.location.href) return

    this.#reset()
  }

  // The tour is being ended by a form (leaving, or the closing screen's button),
  // and what follows is the answer to it, not someone walking away.
  submitted() {
    this.leaving = true
  }

  // A page refresh morphs the page behind the tour and, in doing so, gives
  // back what was taken off it. Take it off again.
  rendered() {
    if (this.phase !== "welcome") this.#coverThePage()
  }

  // ---- inside ------------------------------------------------------------------------------

  #go(index) {
    this.#clear("intro", "unlock", "giveup", "nudge")
    this.index = index
    this.phase = "playing"
    this.asking = false
    this.nudged = false

    this.introTarget.hidden = true
    this.doneTarget.hidden = true
    this.frameTarget.hidden = false
    this.badgeTarget.hidden = false
    this.#lock()
    this.#show()

    // The first screen was fetched while the intro played. Any other is fetched
    // now, every time, so that going back to one starts it over.
    const card = this.stepTargets[index]
    if (this.preloaded === card) {
      this.preloaded = null
      if (this.arrived) this.#settle()
    } else {
      this.#load(card)
    }

    // Whatever happens, a step never leaves the page locked.
    this.#after("giveup", GIVE_UP_MS, () => this.#unlock())
  }

  // The saved screen for a step. The lock waits for it to arrive.
  #load(card) {
    this.arrived = false
    this.stageTarget.src = card.dataset.src
  }

  // A step that has nothing to play hands the screen over soon; one that plays
  // something does it when it is done.
  #settle() {
    this.#after("unlock", SETTLE_MS, () => this.#unlock())
  }

  #installGuards() {
    const doc = this.#document()
    if (!doc) return

    // Nothing in the example may send anything: a form is refused here and by the
    // page's own policy, and a link goes nowhere. What the example does not do
    // says so.
    doc.addEventListener("submit", (event) => {
      event.preventDefault()
      event.stopImmediatePropagation()
      this.#aside()
    }, true)
    doc.addEventListener("click", (event) => {
      if (!event.target.closest?.("a[href]")) return
      event.preventDefault()
      event.stopImmediatePropagation()
      this.#aside()
    }, true)

    this.arrived = true
    if (this.phase === "playing" && this.preloaded == null) this.#settle()
  }

  #document() {
    try {
      return this.stageTarget.contentDocument
    } catch {
      return null
    }
  }

  #lock() {
    this.shieldTarget.hidden = false
    this.stageTarget.tabIndex = -1
    this.stageTarget.blur()
  }

  #unlock() {
    if (this.phase !== "playing") return

    this.#clear("unlock", "giveup", "nudge")
    this.phase = "yours"
    this.nudged = false
    this.shieldTarget.hidden = true
    this.stageTarget.removeAttribute("tabindex")
    this.#show()
    this.#cue()
  }

  #finish() {
    this.#clear("unlock", "giveup", "nudge")
    this.phase = "done"
    this.asking = false
    this.#show()
    this.doneTarget.hidden = false
    this.doneTarget.querySelector("button")?.focus()
  }

  // Everything the tour put on the page, taken off again, and the popup back as
  // it was. What a step was part-way through is lost; that is the point.
  #reset() {
    this.timers.forEach((timer) => clearTimeout(timer))
    this.timers.clear()
    this.#uncoverThePage()
    this.phase = "welcome"
    this.index = null
    this.asking = false
    this.nudged = false

    this.introTarget.hidden = true
    this.doneTarget.hidden = true
    this.frameTarget.hidden = true
    this.badgeTarget.hidden = true
    this.shieldTarget.hidden = true
    this.cueTarget.hidden = true
    this.asideTarget.hidden = true
    this.stepTargets.forEach((card) => (card.hidden = true))
    this.preloaded = null
    this.arrived = false
    this.stageTarget.removeAttribute("src")
    this.stageTarget.removeAttribute("tabindex")
    if (this.hasWelcomeTarget) this.welcomeTarget.hidden = false
  }

  // Which card shows, and which of its parts: the head and the words while a
  // step plays or waits for you, the question while the ✕ asks.
  #show() {
    const moment = this.asking ? "asking" : this.phase
    this.stepTargets.forEach((card, i) => {
      card.hidden = this.phase === "done" || this.index !== i
      card.querySelectorAll("[data-show]").forEach((part) => {
        const shown = part.dataset.show.split(" ").includes(moment)
        part.hidden = !shown || (part.dataset.when === "nudged" && !this.nudged)
      })
    })
  }

  #cardNow() {
    return this.index == null ? null : this.stepTargets[this.index]
  }

  // The card's nudge. Two keyframes of the same shape, taken in turn, so that
  // being nudged twice in a row plays twice.
  #bump(card) {
    if (!card) return
    this.bumps = (this.bumps || 0) + 1
    card.classList.remove("is-bump-a", "is-bump-b")
    void card.offsetWidth
    card.classList.add(this.bumps % 2 ? "is-bump-a" : "is-bump-b")
  }

  // The screen lights once as it is handed over.
  #cue() {
    this.cueTarget.hidden = false
    this.cueTarget.addEventListener("animationend", () => (this.cueTarget.hidden = true), { once: true })
  }

  // A button the example does not do.
  #aside() {
    this.asideTarget.hidden = false
    this.asideTarget.classList.remove("is-showing")
    void this.asideTarget.offsetWidth
    this.asideTarget.classList.add("is-showing")
    this.#after("aside", ASIDE_MS, () => (this.asideTarget.hidden = true))
  }

  // The page behind the tour cannot be reached while it plays: not with the
  // pointer, which the frame covers, and not with the keyboard, which `inert`
  // takes out of the tab order. Everything in the body but this container.
  #coverThePage() {
    document.documentElement.classList.add("is-touring")
    for (const child of document.body.children) {
      if (child === this.element || child.inert) continue
      child.inert = true
      this.covered.push(child)
    }
  }

  #uncoverThePage() {
    document.documentElement.classList.remove("is-touring")
    this.covered.forEach((child) => (child.inert = false))
    this.covered = []
  }

  #after(name, ms, run) {
    this.#clear(name)
    this.timers.set(name, setTimeout(() => {
      this.timers.delete(name)
      run()
    }, ms))
  }

  #clear(...names) {
    names.forEach((name) => {
      clearTimeout(this.timers.get(name))
      this.timers.delete(name)
    })
  }
}
