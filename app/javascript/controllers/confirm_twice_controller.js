import { Controller } from "@hotwired/stimulus"

// The design's two-step delete: the first click asks, the second does it.
// No modal, no browser confirm dialog.
export default class extends Controller {
  static targets = ["label", "button"]
  static values = { question: { type: String, default: "Really delete?" }, timeout: { type: Number, default: 4000 } }

  guard(event) {
    if (this.armed) return

    event.preventDefault()
    event.stopPropagation()

    this.original = this.hasLabelTarget ? this.labelTarget.textContent : null
    if (this.hasLabelTarget) this.labelTarget.textContent = this.questionValue
    this.element.classList.add("is-armed")

    this.timer = setTimeout(() => this.reset(), this.timeoutValue)
  }

  reset() {
    if (!this.armed) return

    if (this.hasLabelTarget && this.original !== null) this.labelTarget.textContent = this.original
    this.element.classList.remove("is-armed")
  }

  // The class *is* the state, rather than a flag beside it. A page that morphs
  // (the profile, the onboarding steps) rewrites this element's attributes from
  // the server's HTML, which disarms the row the way a full re-render always
  // did — where a flag of our own would have survived the morph, leaving a row
  // that looked unarmed and deleted on one click.
  get armed() { return this.element.classList.contains("is-armed") }

  disconnect() {
    if (this.timer) clearTimeout(this.timer)
  }
}
