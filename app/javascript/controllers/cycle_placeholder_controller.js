import { Controller } from "@hotwired/stimulus"

// The create field's hint cycles through a library of ideas, so nobody stares
// at an empty box wondering what counts as an experiment (SPEC §8.4.3).
//
// A span laid over the field rather than a `placeholder` attribute: CSS cannot
// fade placeholder text, and the fade is what stops the swap reading as a
// glitch. Reads its ideas from a data attribute and touches nothing else.
export default class extends Controller {
  static targets = ["input", "hint"]
  static values = { ideas: Array, every: { type: Number, default: 2800 } }

  connect() {
    this.index = 0
    this.show()
    this.typed()
    if (this.ideasValue.length > 1) {
      this.timer = setInterval(() => this.advance(), this.everyValue)
    }
  }

  disconnect() {
    clearInterval(this.timer)
  }

  // Once there is anything in the field the hint is in the way.
  typed() {
    this.hintTarget.hidden = this.inputTarget.value.length > 0
  }

  advance() {
    if (this.hintTarget.hidden) return
    this.index = (this.index + 1) % this.ideasValue.length
    this.show()
  }

  show() {
    // Restarting the animation needs the class off for a frame.
    this.hintTarget.classList.remove("is-turning")
    void this.hintTarget.offsetWidth
    this.hintTarget.textContent = this.ideasValue[this.index]
    this.hintTarget.classList.add("is-turning")
  }
}
