import { Controller } from "@hotwired/stimulus"

// The prototype's two-step delete: the first click asks, the second does it.
// No modal, no browser confirm dialog.
export default class extends Controller {
  static targets = ["label", "button"]
  static values = { question: { type: String, default: "Really delete?" }, timeout: { type: Number, default: 4000 } }

  guard(event) {
    if (this.armed) return

    event.preventDefault()
    event.stopPropagation()

    this.armed = true
    this.original = this.hasLabelTarget ? this.labelTarget.textContent : null
    if (this.hasLabelTarget) this.labelTarget.textContent = this.questionValue
    this.element.classList.add("is-armed")

    this.timer = setTimeout(() => this.reset(), this.timeoutValue)
  }

  reset() {
    this.armed = false
    if (this.hasLabelTarget && this.original !== null) this.labelTarget.textContent = this.original
    this.element.classList.remove("is-armed")
  }

  disconnect() {
    if (this.timer) clearTimeout(this.timer)
  }
}
