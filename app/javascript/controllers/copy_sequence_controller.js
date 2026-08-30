import { Controller } from "@hotwired/stimulus"

// One green button at a time (SPEC §8.10).
//
// Two credentials to paste, and two green buttons side by side is two decisions
// where there is one. So the address goes first, and taking it hands the green
// to the password; taking the password finishes the page. Nothing fetches -
// everything shown is already here, and asking the server again would only risk
// losing it.
export default class extends Controller {
  static targets = ["step", "button", "steps", "done"]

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
  }
}
