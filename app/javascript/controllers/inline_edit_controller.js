import { Controller } from "@hotwired/stimulus"

// Click the text, edit it in place. Enter or moving away commits; Escape puts
// it back the way it was (PLAN §8.5).
const HIDDEN = "is-hidden"

export default class extends Controller {
  static targets = ["label", "form", "field"]

  start() {
    this.original = this.fieldTarget.value
    this.labelTarget.classList.add(HIDDEN)
    this.formTarget.classList.remove(HIDDEN)
    this.fieldTarget.focus()
    const end = this.fieldTarget.value.length
    this.fieldTarget.setSelectionRange(end, end)
  }

  key(event) {
    if (event.key === "Enter") {
      event.preventDefault()
      this.commit()
    } else if (event.key === "Escape") {
      event.preventDefault()
      this.cancel()
    }
  }

  commit() {
    if (this.formTarget.classList.contains(HIDDEN)) return
    if (this.fieldTarget.value === this.original) return this.cancel()
    this.formTarget.requestSubmit()
  }

  cancel() {
    this.fieldTarget.value = this.original
    this.formTarget.classList.add(HIDDEN)
    this.labelTarget.classList.remove(HIDDEN)
  }
}
