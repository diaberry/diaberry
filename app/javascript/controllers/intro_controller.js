import { Controller } from "@hotwired/stimulus"

// The intro's three lines each hold the stage for a moment, then the wizard
// moves on by itself. People who asked for less motion go straight through.
export default class extends Controller {
  static values = { url: String, delay: { type: Number, default: 5600 } }

  connect() {
    const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    this.timer = setTimeout(() => this.go(), reduced ? 0 : this.delayValue)
  }

  disconnect() {
    if (this.timer) clearTimeout(this.timer)
  }

  go() {
    if (window.Turbo) window.Turbo.visit(this.urlValue)
    else window.location.assign(this.urlValue)
  }
}
