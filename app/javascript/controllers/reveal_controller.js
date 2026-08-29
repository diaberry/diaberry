import { Controller } from "@hotwired/stimulus"

// Unmask a secret for a few seconds, then hide it again on its own.
//
// Only ever used on a page that already carries the plaintext: the password is
// hashed at rest, so there is nothing for a later page to reveal and nothing
// here fetches (SPEC §6.6, §7.3).
export default class extends Controller {
  static targets = ["masked", "plain", "icon"]
  static values = { ms: { type: Number, default: 6000 } }

  show(event) {
    event?.preventDefault()
    this.swap(true)
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.swap(false), this.msValue)
  }

  swap(shown) {
    this.maskedTarget.hidden = shown
    this.plainTarget.hidden = !shown
    if (this.hasIconTarget) this.iconTarget.classList.toggle("icon-swap--on", shown)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
