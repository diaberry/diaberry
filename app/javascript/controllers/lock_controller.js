import { Controller } from "@hotwired/stimulus"

// The card that locks a full backup with a password before it downloads
// (SPEC §8.12.7). It opens from the download's own button, and the button that
// finishes it is the passkey one: this controller stands in front of the
// `webauthn` one on that button and says no, in words, before a device is asked
// to confirm a download that the server would turn away.
//
// It checks what the server checks (`Berry::Password`) and the server checks it
// again: this is only so that a mistake costs no tap. The rules and every
// sentence come in as values, from the same place the server's do, so the two
// cannot say different things.
//
// The password is never kept: the fields go back to what the page was drawn with
// (the suggestion, and an empty box) as soon as the form has gone, and when the
// card is closed.
export default class extends Controller {
  static targets = ["panel", "toggle", "password", "confirmation", "error", "copyLabel"]
  static values = {
    minimum: Number,
    distinct: Number,
    mismatch: String,
    short: String,
    plain: String,
    copied: String
  }

  // In the delete dialog the card is the dialog's whole content while it is open,
  // so a dialog shut with the card open would open again as the card and without
  // its question. The card goes back to closed with the dialog. Only a dialog that
  // is shut: `dialog` shuts and re-shows one the server drew open, to make it
  // modal, and its close event arrives after the dialog is open again.
  connect() {
    this.dialog = this.element.closest("dialog")
    this.dialogClosed = () => { if (!this.dialog.open) this.shut() }
    this.dialog?.addEventListener("close", this.dialogClosed)
  }

  toggle(event) {
    event?.preventDefault()
    this.panelTarget.hidden ? this.open() : this.close()
  }

  open() {
    this.panelTarget.hidden = false
    this.toggleTarget.setAttribute("aria-expanded", "true")
    this.confirmationTarget.focus({ preventScroll: true })
  }

  close(event) {
    event?.preventDefault()
    this.shut()
    this.toggleTarget.focus({ preventScroll: true })
  }

  shut() {
    this.reset()
    this.panelTarget.hidden = true
    this.toggleTarget.setAttribute("aria-expanded", "false")
  }

  // What is in the first box, whether it is the suggestion or something typed
  // over it, so a person who changed their mind about which to keep copies the
  // one that will be used.
  async copy(event) {
    event?.preventDefault()
    try {
      await navigator.clipboard.writeText(this.passwordTarget.value)
    } catch {
      this.passwordTarget.select()
      return
    }

    if (!this.hasCopyLabelTarget) return
    this.original ??= this.copyLabelTarget.textContent
    this.copyLabelTarget.textContent = this.copiedValue
    clearTimeout(this.timer)
    this.timer = setTimeout(() => { this.copyLabelTarget.textContent = this.original }, 2000)
  }

  // Runs before the passkey button's own action, on the same click. A problem
  // stops that one from running at all.
  check(event) {
    const problem = this.problem(this.passwordTarget.value, this.confirmationTarget.value)
    if (!problem) {
      this.say("")
      return
    }

    event.preventDefault()
    event.stopImmediatePropagation()
    this.say(problem)
    ;(problem === this.mismatchValue ? this.confirmationTarget : this.passwordTarget).focus({ preventScroll: true })
  }

  // The form is on its way, and what it carries was read when it started.
  // Afterwards is too late to ask the browser for the fields' values, and
  // soon enough to take them out of the page.
  sent() {
    setTimeout(() => this.close(), 400)
  }

  reset() {
    this.passwordTarget.value = this.passwordTarget.defaultValue
    this.confirmationTarget.value = ""
    this.say("")
  }

  problem(password, confirmation) {
    const text = password.normalize("NFC")
    const characters = [...text]
    if (characters.length < this.minimumValue) return this.shortValue
    if (new Set(characters).size < this.distinctValue) return this.plainValue
    if (confirmation.normalize("NFC") !== text) return this.mismatchValue
    return ""
  }

  say(text) {
    if (!this.hasErrorTarget) return
    this.errorTarget.textContent = text
    this.errorTarget.hidden = text === ""
  }

  disconnect() {
    clearTimeout(this.timer)
    this.dialog?.removeEventListener("close", this.dialogClosed)
  }
}
