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
// a saved screen, the cursor that plays it (`tour_cursor`, `tour_scripts`), the
// ✕ that asks first, and the closing screen. The tour is for watching: the screen
// is locked from the moment a step begins and stays locked after the cursor has
// finished, and trying things happens in the person's own Diary afterwards.
// Whatever ends the tour for good — leaving, the closing screen's button, "I
// already know how it works" — is a form, so it needs nothing from here.
//
// Desktop only (SPEC §7.5): the server leaves the whole thing out for a phone
// and the stylesheet hides it under 860px and on a touch screen. This is the
// third layer, for anything that ever starts a tour from a screen the other two
// let through, and for a window that shrinks while one plays. A laptop with a
// touch screen reports a fine primary pointer and keeps it; an iPad does not.
const DESKTOP = "(min-width: 860px) and (pointer: fine)"

// The design's own timings: the two intro lines, one at a time, and how long a
// step that plays nothing takes to count as played. A step that does play
// something counts as played when it has finished; the long one is what makes
// sure a step can never leave Next hidden for good (SPEC §8.13).
const INTRO_MS = 4600
const SETTLE_MS = 1500
const GIVE_UP_MS = 150000
const NUDGE_MS = 4500 // long enough to read the watching line, two sentences

export default class extends Controller {
  static targets = ["welcome", "frame", "stage", "shield", "intro", "done", "step", "cursor", "ripple", "caption"]

  connect() {
    this.phase = "welcome"
    this.index = null
    this.asking = false
    this.nudged = false
    this.timers = new Map()
    this.covered = []
    this.leaving = false
    this.loading = 0
    this.player = null

    // Every screen by name, as the server drew its address. The cursor never
    // presses something the example refuses (a script that did would be a bug the
    // system tests catch), so there is nothing here to say to a person about it.
    this.stage = new Stage(this.stageTarget, {
      screens: JSON.parse(this.frameTarget.dataset.screens || "{}"),
      refused: () => {}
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

  // "Watch again": the step's screen goes back to its start and the cursor plays
  // it again, as if the step had just begun. The link has just hidden itself, so
  // the keyboard is put on the card rather than left with nothing.
  replay() {
    if (this.phase !== "watched") return

    this.#go(this.index)
    this.#cardNow()?.focus()
  }

  // A click on the shield, while a step plays or after: the card gives a nudge and
  // says that the screen is only for watching.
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
  //
  // It also stops being permanent, because the closing screen's answer is a
  // redirect to the Diary, and from the Diary that is a refresh of the page it is
  // on: Turbo morphs it, and a morph keeps a permanent element the new page does
  // not draw. The closing screen stayed up over a page that was out of reach, and
  // its button seemed to do nothing. Not permanent, the morph takes the tour away
  // with the rest of what the new page does not have.
  submitted() {
    this.leaving = true
    this.element.removeAttribute("data-turbo-permanent")
  }

  // A page refresh morphs the page behind the tour and, in doing so, gives
  // back what was taken off it. Take it off again.
  rendered() {
    if (this.phase !== "welcome") this.#coverThePage()
  }

  // ---- inside ------------------------------------------------------------------------------

  #go(index) {
    this.#clear("intro", "settle", "giveup", "nudge")
    this.#stopPlaying()
    this.index = index
    this.phase = "playing"
    this.asking = false
    this.nudged = false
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

    // Whatever happens, a step counts as played in the end.
    this.#after("giveup", GIVE_UP_MS, () => this.#watched())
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

  // The screen is there: play the step on it. When it is done the step counts as
  // played; a step with nothing to play counts as played soon.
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
        if (finished && this.player === player) this.#watched()
      })
      .catch((error) => {
        // A script that cannot finish must not keep Next from showing.
        console.error(error)
        if (this.player === player) this.#watched()
      })
  }

  #settle() {
    this.#after("settle", SETTLE_MS, () => this.#watched())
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

  // The step has played: the card says so and shows Next. The screen stays locked
  // (the shield and the frame's place out of the tab order are left as they are),
  // because nothing on a saved copy answers a person.
  #watched() {
    if (this.phase !== "playing") return

    this.#clear("settle", "giveup", "nudge")
    // Counted as played by the give-up while a script still runs: it stops where it is.
    this.#stopPlaying()
    this.phase = "watched"
    this.nudged = false
    // The cursor's own presses can leave the keyboard's focus inside the frame (a
    // dialog it opened takes it), and from there Tab would walk the copy. Take it
    // out: the keyboard reaches the card and nothing else.
    this.stageTarget.blur()
    this.#show()
  }

  #finish() {
    this.#clear("settle", "giveup", "nudge")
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

    this.introTarget.hidden = true
    this.doneTarget.hidden = true
    this.frameTarget.hidden = true
    this.shieldTarget.hidden = true
    this.cursorTarget.hidden = true
    this.stepTargets.forEach((card) => (card.hidden = true))
    this.preloaded = null
    this.arrived = false
    this.stageTarget.removeAttribute("src")
    this.stageTarget.removeAttribute("tabindex")
    if (this.hasWelcomeTarget) this.welcomeTarget.hidden = false
  }

  // Which card shows, and which of its parts: the head and the words while a
  // step plays and after it has, the question while the ✕ asks.
  #show() {
    const moment = this.asking ? "asking" : this.phase
    this.stepTargets.forEach((card, i) => {
      card.hidden = this.phase === "done" || this.index !== i
      card.querySelectorAll("[data-show]").forEach((part) => {
        const shown = part.dataset.show.split(" ").includes(moment)
        const when = part.dataset.when
        part.hidden = !shown ||
          (when === "nudged" && !this.nudged) ||
          (when === "unnudged" && this.nudged)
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
