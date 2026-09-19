import { Controller } from "@hotwired/stimulus"

// One green button at a time (SPEC §8.10).
//
// Two credentials to paste, and two green buttons side by side is two decisions
// where there is one. So the address goes first, and taking it hands the green
// to the password; taking the password finishes the page. Nothing fetches -
// everything shown is already here, and asking the server again would only risk
// losing it.
export default class extends Controller {
  static targets = ["step", "button", "steps", "done", "heading"]

  advance(event) {
    // `closest` rather than currentTarget: the button carries two actions, and
    // this one must find itself whichever listener the browser is inside.
    const button = event.target.closest("[data-copy-sequence-target='button']")
    const index = this.buttonTargets.indexOf(button)
    if (index < 0) return

    const step = this.stepTargets[index]
    if (step) step.classList.add("link-field--taken")
    button.classList.remove("pill--primary")
    button.disabled = true

    const next = this.buttonTargets[index + 1]
    if (next) {
      this.stepTargets[index + 1]?.classList.remove("link-field--waiting")
      next.disabled = false
      next.classList.add("pill--primary")
      return
    }

    // That was the last one. The two halves are siblings inside this
    // controller, so the done panel is a target rather than another page.
    if (this.hasStepsTarget) this.stepsTarget.hidden = true
    if (this.hasDoneTarget) this.doneTarget.hidden = false
    this.land()
  }

  // A swap is not a visit, so nothing moves the page for us. The password is
  // the last field on a long card, so it is taken from the bottom of the
  // screen - and the done panel then arrives under a scroll position nobody
  // wants any more (user report: "the site should scroll to the top"). Measured on
  // a 390px phone: 68px down on the setup page, where the done panel is the
  // taller of the two and the browser has no reason to correct anything, and
  // 112px on the invite, where it only corrects that far by accident. Either
  // way the berry and the green tick are above the fold.
  //
  // On the next frame, not this one: the panel was `hidden` a line ago and has
  // no layout yet, and a scroll aimed at a document that is still the old
  // height lands somewhere else once it is not.
  land() {
    requestAnimationFrame(() => {
      window.scrollTo({ top: 0, behavior: this.reducedMotion ? "auto" : "smooth" })

      // Focus follows the eye. It is sitting on a button that has just been
      // hidden, which leaves a keyboard with nowhere to go next and tells a
      // screen reader nothing happened. `preventScroll` leaves the moving to
      // the line above, which goes to the top of the page rather than to the
      // heading partway down it.
      if (this.hasHeadingTarget) this.headingTarget.focus({ preventScroll: true })
    })
  }

  get reducedMotion() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
  }
}
