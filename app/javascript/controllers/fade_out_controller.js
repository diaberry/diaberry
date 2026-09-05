import { Controller } from "@hotwired/stimulus"

// A status line that takes itself away (SPEC §8.4.3). Two values so the fade
// and the removal are the same two numbers the CSS uses: the class starts the
// animation out, and the element goes when it has finished.
export default class extends Controller {
  static values = { after: { type: Number, default: 4600 },
                    gone: { type: Number, default: 4980 } }

  connect() {
    this.leaving = setTimeout(() => this.element.classList.add("is-leaving"), this.afterValue)
    this.removal = setTimeout(() => { this.element.hidden = true }, this.goneValue)
  }

  disconnect() {
    clearTimeout(this.leaving)
    clearTimeout(this.removal)
  }
}
