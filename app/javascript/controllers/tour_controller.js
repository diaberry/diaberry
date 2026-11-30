import { Controller } from "@hotwired/stimulus"

// The onboarding tour (SPEC §8.13). Every word it shows is drawn by the server;
// this holds no sentences, reads what it needs from the markup and never
// fetches: the one thing the tour saves goes by a form Turbo submits.
//
// What there is of it so far is the welcome card. "I already know how it works"
// is a form and needs nothing from here. What is here is the part a form cannot
// do: bringing the card back for Profile's "Restart the tour", and the same
// desktop test the stylesheet applies.
//
// Desktop only (SPEC §7.5): the server leaves the whole thing out for a phone
// and the stylesheet hides it under 860px and on a touch screen. This is the
// third layer, for anything that ever starts a tour from a screen the other two
// let through. A laptop with a touch screen reports a fine primary pointer and
// keeps it; an iPad does not.
const DESKTOP = "(min-width: 860px) and (pointer: fine)"

export default class extends Controller {
  static targets = ["welcome"]

  get desktop() {
    return window.matchMedia(DESKTOP).matches
  }

  // "Let's start". The intro and the steps are not built yet, so there is
  // nothing to play; the button is in the card because the card is.
  start(event) {
    event?.preventDefault()
    if (!this.desktop) return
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
}
