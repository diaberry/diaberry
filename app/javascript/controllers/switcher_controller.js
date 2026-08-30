import { Controller } from "@hotwired/stimulus"

// A segmented control: two radio inputs and a CSS `:has()` rule do the showing
// and hiding, the way the install dialog's platform switch does (SPEC §7.3).
// This exists only to move focus into the pane that just appeared, so a
// keyboard lands somewhere sensible.
export default class extends Controller {
  static targets = ["pane"]

  pick(event) {
    const wanted = event.target.value
    const pane = this.paneTargets.find((element) => element.dataset.pane === wanted)
    pane?.querySelector("button, a, input")?.focus({ preventScroll: true })
  }
}
