import { Controller } from "@hotwired/stimulus"

// Copy one value to the clipboard and say so. The value is a data attribute,
// never read out of the DOM, so what is copied is exactly what the server put
// there (SPEC §7.3).
export default class extends Controller {
  static targets = ["label", "next"]
  static values = {
    text: String,
    copiedLabel: { type: String, default: "Copied" },
    revertMs: { type: Number, default: 2000 }
  }

  async copy(event) {
    event?.preventDefault()
    try {
      await navigator.clipboard.writeText(this.textValue)
    } catch {
      return
    }

    if (this.hasLabelTarget) {
      this.original ??= this.labelTarget.textContent
      this.labelTarget.textContent = this.copiedLabelValue
      clearTimeout(this.timer)
      this.timer = setTimeout(() => this.revert(), this.revertMsValue)
    }

    // The invite page walks one green button along a sequence: once this one
    // has been used, the next step is the one that looks like the action.
    if (this.hasNextTarget) this.nextTarget.classList.add("pill--primary")
  }

  revert() {
    if (this.hasLabelTarget && this.original) this.labelTarget.textContent = this.original
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
