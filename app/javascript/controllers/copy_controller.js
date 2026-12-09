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
      // Said, for whoever has a way round it: the backup key's screen shows the
      // key when this happens, so it can be selected and copied by hand.
      this.dispatch("failed")
      return
    }

    this.done()
  }

  // The person selected the value and copied it themselves (⌘C), which is the
  // same as pressing the button for what comes next, and the way out when the
  // browser will not let a page write to the clipboard. Only the whole value
  // counts: copying a heading is not copying the key.
  copied() {
    if (window.getSelection()?.toString().trim() === this.textValue) this.done()
  }

  done() {
    if (this.hasLabelTarget) {
      this.original ??= this.labelTarget.textContent
      this.labelTarget.textContent = this.copiedLabelValue
      clearTimeout(this.timer)
      this.timer = setTimeout(() => this.revert(), this.revertMsValue)
    }

    // The invite page walks one green button along a sequence: once this one
    // has been used, the next step is the one that looks like the action. A
    // next step that was waiting (disabled, as the backup key's "I saved it" is
    // until the key has been copied) is let go.
    if (this.hasNextTarget) {
      this.nextTarget.classList.add("pill--primary")
      this.nextTarget.disabled = false
      this.nextTarget.removeAttribute("aria-disabled")
    }
  }

  revert() {
    if (this.hasLabelTarget && this.original) this.labelTarget.textContent = this.original
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
