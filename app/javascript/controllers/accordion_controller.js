import { Controller } from "@hotwired/stimulus"
import { fold, unfold, reducedMotion, FOLD_MS, EASING } from "controllers/fold"

// If the swap a collapse was started for never arrives, put the panel back
// rather than leave one that says it is open showing nothing. A failed visit
// says so at once (`fail`, below); this is only for one that never answers.
// It was 1.5s, and over mobile data an answer that slow is an ordinary one:
// the panel unfolded again under the finger and then vanished when the swap
// landed.
const GIVE_UP_MS = 15000
// How long a wait a panel already opened on the page hides before the frame
// dims to say it is still waiting.
const DIM_AFTER_MS = 1500
// The chevron on the press that opened a panel. Every one of them already
// declares `transition: transform` and none of them ever ran it: the frame
// hands back a new caret already at its destination, and a transition needs
// something to travel from (user report: "like in TIR on right rail... it also
// turns properly not just jumps from position A to B"). The rail's own caret
// is the exception — that element survives, so its CSS is enough.
const CARET = "[data-caret]"
const TURN = 180
// On the frame while a panel it already opened waits for the visit behind it.
const AHEAD = "is-ahead"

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
//
// `data-accordion-opens` is the other half, for a panel cheap enough to be in
// the page while it is shut (a run's, §8.4.3): it is there `hidden`, the press
// unfolds it at once, and the visit behind it carries on. By the time the
// swap lands the panel is already open, so it is the same key and nothing
// grows twice.
//
// And a press whose answer is already known is answered where it was pressed:
// `data-accordion-picks` lights the card you touched and lets go of the one
// that was lit. The report builder's two presets are this. On a phone the visit
// behind a press takes as long as the connection does, and until it landed the
// whole builder sat dimmed with nothing changed — half a second of looking
// frozen. The swap then draws what the server says in place of what was drawn
// here, and a visit that never answers puts the press back.
//
// Only for a link that is the whole state it leads to. A switch is "what is on
// screen, plus this one change", so answered early and pressed again before the
// first answer, the second would be built from a page that did not have the
// first, and lose it.
export default class extends Controller {
  connect() {
    this.undos = []
    this.intercept = (event) => this.take(event)
    this.watchPress = (event) => { this.mayClose(event); this.mayOpen(event); this.mayAnswer(event) }
    this.fail = () => { this.settled(); this.element.classList.remove(AHEAD); this.putBack() }
    this.element.addEventListener("turbo:before-frame-render", this.intercept)
    this.element.addEventListener("click", this.watchPress)
    this.element.addEventListener("turbo:fetch-request-error", this.fail)
    this.element.addEventListener("turbo:frame-missing", this.fail)
  }

  disconnect() {
    this.element.removeEventListener("turbo:before-frame-render", this.intercept)
    this.element.removeEventListener("click", this.watchPress)
    this.element.removeEventListener("turbo:fetch-request-error", this.fail)
    this.element.removeEventListener("turbo:frame-missing", this.fail)
    this.undos = []
    delete this.element.dataset.awaiting
    this.settled()
  }

  // Turbo's own hook for taking the swap over. `turbo:frame-render` arrives a
  // few frames after the children have changed — too late: the new height has
  // already been painted. Running inside `render` puts the measurement before
  // the swap and the animation after it, in one task, where nothing can be
  // painted between them.
  take(event) {
    const render = event.detail.render

    event.detail.render = async (currentFrame, newFrame) => {
      // A panel on its way out finishes going before its replacement lands,
      // and one on its way in finishes arriving. Measured after, so the frame
      // is the height it is about to be swapped from.
      await this.closing?.finished?.catch(() => {})
      await this.opening?.finished?.catch(() => {})
      this.element.classList.remove(AHEAD)
      // What the server drew is about to replace what a press drew here, so
      // there is nothing left to put back and nothing left to wait for.
      this.undos = []
      delete this.element.dataset.awaiting
      const before = this.keys()
      const from = this.element.getBoundingClientRect().height
      await this.swap(render, currentFrame, newFrame, from)

      // One panel arrived: that one grows. Its own children count as part of
      // it — a section of the Therapy sheet can arrive with a group already
      // open inside it — so what matters is the outermost. None, or two side
      // by side, is not an opening: it is a page that answered differently.
      const arrived = this.panels().filter((panel) => !before.includes(panel.dataset.accordionKey))
      const outermost = arrived.filter((panel) => !arrived.some((other) => other.contains(panel) && other !== panel))

      if (outermost.length === 1) this.reveal(outermost[0])
      else this.foldFrame(from)
    }
  }

  // Turbo's swap, with the frame held at the height it had. Turbo empties the
  // frame and then fills it, and a browser that lays the page out between the
  // two (Chrome does, once a stylesheet holds a container query) sees a page a
  // frame shorter and clamps the scroll position to it: the reader is thrown
  // up the page by the press that was meant to leave them where they were. A
  // floor under the frame's height for the length of the swap makes that
  // layout harmless, and it is let go in the same task, before anything is
  // painted, so what follows (the fold, the reveal) measures a free frame.
  async swap(render, currentFrame, newFrame, from) {
    this.element.style.minHeight = `${from}px`
    try {
      await render(currentFrame, newFrame)
    } finally {
      this.element.style.minHeight = ""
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
    this.turn(event.target.closest("[data-accordion-closes]"), TURN, 0, "forwards")
    this.giveUp = setTimeout(() => this.settled(), GIVE_UP_MS)
    this.keepBright()
  }

  // The frame is not dimmed for a wait the press has already answered: a panel
  // that shut at the press needs no "please wait" over everything around it,
  // and the dim then lifting again read as the screen blinking (a phone, where
  // the visit behind the press takes as long as the connection does). If the
  // answer is slow enough that it is worth saying so, it dims after all.
  keepBright() {
    clearTimeout(this.brightTimer)
    this.element.classList.add(AHEAD)
    this.brightTimer = setTimeout(() => this.element.classList.remove(AHEAD), DIM_AFTER_MS)
  }

  // The press half of an open, for a panel already in the page. Its caret is
  // held turned until the swap hands back one the CSS draws turned; the frame
  // is kept from dimming for a wait that is no longer on screen.
  mayOpen(event) {
    const press = event.target.closest?.("[data-accordion-opens]")
    const key = press?.dataset?.accordionOpens
    const panel = key && [ ...this.element.querySelectorAll("[data-accordion-key][hidden]") ]
      .find((candidate) => candidate.dataset.accordionKey === key)
    if (!panel) return

    this.settled()
    panel.hidden = false
    this.keepBright()

    const to = panel.getBoundingClientRect().height
    if (!to || !panel.animate || reducedMotion()) return

    this.folding = panel
    this.opening = this.animation = fold(panel, 0, to)
    this.turn(press, 0, TURN, "forwards")
    this.animation.finished.then(() => {
      unfold(panel)
      if (this.folding === panel) this.folding = null
    }, () => {})
  }

  // A card to light, for a press that is a link whose answer is already in its
  // own address. `data-accordion-picks` names the class that marks the chosen
  // one; the others are the pressed card's siblings carrying the same attribute.
  mayAnswer(event) {
    const press = event.target.closest?.("[data-accordion-picks]")
    if (!press) return

    const name = press.dataset.accordionPicks
    const group = [ ...press.parentElement.children ].filter((card) => card.dataset.accordionPicks === name)
    const before = group.map((card) => [ card, card.classList.contains(name) ])

    group.forEach((card) => card.classList.toggle(name, card === press))
    this.answered(() => before.forEach(([ card, had ]) => card.classList.toggle(name, had)))
  }

  // The screen has answered the press, so the frame is not dimmed to say
  // "wait" about it; and what the press changed is remembered in case the
  // visit behind it never comes back. `data-awaiting` is on the frame until
  // the swap lands or the visit fails: what the page's own forms would send is
  // still what the server last said, and the stylesheet holds them back for
  // that long. Turbo's `aria-busy` is not that signal — two presses in a row
  // overlap, and the first one finishing clears it under the second.
  answered(undo) {
    this.undos.push(undo)
    this.element.dataset.awaiting = ""
    this.keepBright()
  }

  // The visit failed: the page goes back to what the server last said.
  putBack() {
    const undos = this.undos.reverse()
    this.undos = []
    delete this.element.dataset.awaiting
    undos.forEach((undo) => undo())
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
    // The press that opened it is the one that now says it can shut it, which
    // is where its caret is.
    this.turn(this.element.querySelector(this.closesSelector(panel)), 0, TURN)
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

  // The chevron, through the same half-turn the panel takes to open. Opening
  // needs no fill: the CSS holds it at 180° once the animation lets go, and
  // that is where it lands. Closing does: the caret has to stay where it
  // arrived until the swap replaces it with one the CSS already draws flat.
  turn(press, from, to, fill = "none") {
    const caret = press?.querySelector(CARET)
    if (!caret?.animate || reducedMotion()) return

    this.turning?.cancel()
    this.turning = caret.animate(
      { transform: [ `rotate(${from}deg)`, `rotate(${to}deg)` ] },
      { duration: FOLD_MS, easing: EASING, fill }
    )
  }

  closesSelector(panel) {
    return `[data-accordion-closes="${CSS.escape(panel.dataset.accordionKey)}"]`
  }

  // Where every animation ends, and where one interrupted halfway is put: no
  // inline height, no clipping, and nothing held open — or shut — by an
  // animation that has finished.
  settled() {
    clearTimeout(this.giveUp)
    clearTimeout(this.brightTimer)
    this.element.classList.remove(AHEAD)
    this.animation?.cancel()
    this.turning?.cancel()
    this.animation = this.closing = this.opening = this.turning = null
    this.element.style.height = ""
    unfold(this.folding)
    this.folding = null
  }
}
