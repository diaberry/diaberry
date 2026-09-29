import { Controller } from "@hotwired/stimulus"
import { fold, unfold, reducedMotion } from "controllers/fold"

// "Try an experiment" and the create card's Cancel, answered on the page
// (SPEC §8.4.3). Both used to be visits: the card waited a round trip to open,
// and Cancel folded it away onto an empty gap where the button had been until
// the answer brought the button back — over mobile data, seconds of nothing.
//
// The blank card is in the page `hidden` beside the button, so a press swaps
// the two and grows the card the way `accordion` grows a panel that arrived.
// Nothing is saved until Start, which is a real submit. Both links keep their
// href for a page without JavaScript.
export default class extends Controller {
  static targets = ["invite", "card"]

  open(event) {
    event.preventDefault()
    this.stop()
    this.inviteTarget.hidden = true
    this.cardTarget.hidden = false

    const to = this.cardTarget.getBoundingClientRect().height
    if (!to || !this.cardTarget.animate || reducedMotion()) return
    this.animation = fold(this.cardTarget, 0, to)
    this.animation.finished.then(() => this.stop(), () => {})
  }

  cancel(event) {
    event.preventDefault()
    this.stop()
    const card = this.cardTarget
    const from = card.getBoundingClientRect().height
    if (!from || !card.animate || reducedMotion()) return this.shut()

    this.animation = fold(card, from, 0, { fill: "forwards" })
    this.animation.finished.then(() => this.shut(), () => {})
  }

  // The button back, and the card as it was drawn: a second open is a fresh
  // one, as it was when each open was a visit. The input event is what tells
  // the cycling hint the field is empty again.
  shut() {
    this.cardTarget.hidden = true
    this.stop()
    const form = this.cardTarget.querySelector("form")
    form?.reset()
    form?.querySelector("[data-cycle-placeholder-target='input']")
      ?.dispatchEvent(new Event("input", { bubbles: true }))
    this.inviteTarget.hidden = false
  }

  stop() {
    this.animation?.cancel()
    this.animation = null
    unfold(this.cardTarget)
  }
}
