import { Controller } from "@hotwired/stimulus"
import Cursor from "controllers/tour_cursor"
import scripts from "controllers/tour_scripts"
import Stage from "controllers/tour_stage"

// The onboarding tour (SPEC §8.13). Every word it shows is drawn by the server
// and shown or hidden from here; this holds no sentences, reads what it needs
// from the markup and never fetches. The one thing the tour saves goes by a form
// Turbo submits, and the screens it plays on are a frame asking for a saved page.
//
// What it does: the welcome card's "Let's start", the intro, a step at a time on
// a saved screen, the cursor that plays it (`tour_cursor`, `tour_scripts`) with
// the lock while it does and the unlock after, the ✕ that asks first, and the
// closing screen. Whatever ends the tour for good — leaving,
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
const HINT_MS = 4200

export default class extends Controller {
  static targets = ["welcome", "frame", "stage", "shield", "cue", "aside", "intro", "done", "step", "cursor", "ripple", "caption"]

  connect() {
    this.phase = "welcome"
    this.index = null
    this.asking = false
    this.nudged = false
    this.hinted = false
    this.timers = new Map()
    this.covered = []
    this.leaving = false
    this.loading = 0
    this.player = null

    // Every screen by name, as the server drew its address; a press the example
    // does not do comes back as `refused`.
    this.stage = new Stage(this.stageTarget, {
      screens: JSON.parse(this.frameTarget.dataset.screens || "{}"),
      refused: (element) => this.#refused(element)
    })
    this.shrunk = (event) => { if (!event.matches) this.#reset() }
    this.screen = window.matchMedia(DESKTOP)
    this.screen.addEventListener("change", this.shrunk)
  }

  disconnect() {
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
    this.#clear("intro", "unlock", "giveup", "nudge", "hint")
    this.#stopPlaying()
    this.index = index
    this.phase = "playing"
    this.asking = false
    this.nudged = false
    this.hinted = false
    this.stage.hops = JSON.parse(this.stepTargets[index].dataset.hops || "{}")

    this.introTarget.hidden = true
    this.doneTarget.hidden = true
    this.frameTarget.hidden = false
    this.#lock()
    this.#show()

    // The first screen was fetched while the intro played. Any other is fetched
    // now, every time, so that going back to one starts it over.
    const card = this.stepTargets[index]
    if (this.preloaded === card) {
      this.preloaded = null
      if (this.arrived) this.#begin()
    } else {
      this.#load(card)
    }

    // Whatever happens, a step never leaves the page locked.
    this.#after("giveup", GIVE_UP_MS, () => this.#unlock())
  }

  // The saved screen for a step. The lock waits for it to arrive.
  #load(card) {
    this.arrived = false
    const loading = ++this.loading
    this.stage.open(card.dataset.src).then(() => {
      if (loading !== this.loading) return

      this.arrived = true
      if (this.phase === "playing" && this.preloaded == null) this.#begin()
    })
  }

  // The screen is there: play the step on it, and hand it over when it is done.
  // A step with nothing to play hands it over soon.
  #begin() {
    const card = this.#cardNow()
    const script = card && scripts[card.dataset.key]
    if (!script) return this.#settle()

    const says = JSON.parse(card.dataset.says || "{}")
    const player = new Cursor({
      cursor: this.cursorTarget, ripple: this.rippleTarget, caption: this.captionTarget, stage: this.stage, avoid: card
    })
    this.player = player

    player.play((verbs) => script(verbs, { stage: this.stage, says }))
      .then((finished) => {
        if (finished && this.player === player) this.#unlock()
      })
      .catch((error) => {
        // A script that cannot finish must not leave the screen locked.
        console.error(error)
        if (this.player === player) this.#unlock()
      })
  }

  #settle() {
    this.#after("unlock", SETTLE_MS, () => this.#unlock())
  }

  #stopPlaying() {
    this.player?.cancel()
    this.player = null
  }

  #lock() {
    this.shieldTarget.hidden = false
    this.stageTarget.tabIndex = -1
    this.stageTarget.blur()
  }

  #unlock() {
    if (this.phase !== "playing") return

    this.#clear("unlock", "giveup", "nudge", "hint")
    // Handed over by the give-up while a script still runs: it stops where it is.
    this.#stopPlaying()
    this.phase = "yours"
    this.nudged = false
    this.hinted = false
    this.shieldTarget.hidden = true
    this.stageTarget.removeAttribute("tabindex")
    this.#show()
    this.#cue()
  }

  #finish() {
    this.#clear("unlock", "giveup", "nudge", "hint")
    this.#stopPlaying()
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
    this.#stopPlaying()
    this.stage.close()
    this.loading++
    this.#uncoverThePage()
    this.phase = "welcome"
    this.index = null
    this.asking = false
    this.nudged = false
    this.hinted = false

    this.introTarget.hidden = true
    this.doneTarget.hidden = true
    this.frameTarget.hidden = true
    this.shieldTarget.hidden = true
    this.cueTarget.hidden = true
    this.cursorTarget.hidden = true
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
        const when = part.dataset.when
        part.hidden = !shown ||
          (when === "nudged" && !this.nudged) ||
          (when === "hinted" && !this.hinted) ||
          (when === "unhinted" && this.hinted)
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

  // Something pressed that the example does not do. A day, in a step that says
  // where days open, answers with where: the card says so and its button
  // beckons. Anything else says it is not part of the example.
  #refused(element) {
    const day = element?.closest?.("[data-tour~=day]")
    if (day && this.phase === "yours" && this.#cardNow()?.querySelector("[data-when=hinted]")) this.#hint()
    else this.#aside()
  }

  #hint() {
    this.hinted = true
    this.#show()

    const next = this.#cardNow().querySelector("[data-action~='tour#next']")
    next.classList.remove("is-pulse")
    void next.offsetWidth
    next.classList.add("is-pulse")
    next.addEventListener("animationend", () => next.classList.remove("is-pulse"), { once: true })

    this.#after("hint", HINT_MS, () => {
      this.hinted = false
      this.#show()
    })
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
