import { Controller } from "@hotwired/stimulus"

// Opens and closes a <dialog>: backdrop click and Escape both close it, unless
// the dialog is one the user must answer.
//
// The controller can sit on the <dialog> itself (a dialog the server rendered
// open) or on a wrapper that also holds the button that opens it — in which
// case the dialog is the `panel` target.
export default class extends Controller {
  static targets = ["panel"]
  static values = { dismissable: { type: Boolean, default: true } }

  connect() {
    this.onCancel = (event) => { if (!this.dismissableValue) event.preventDefault() }
    this.dialog.addEventListener("cancel", this.onCancel)

    // A dialog rendered with `open` is not modal until it is shown as one.
    if (this.dialog.open && !this.dialog.dataset.modalShown) {
      this.dialog.dataset.modalShown = "true"
      if (typeof this.dialog.showModal === "function") {
        this.dialog.close()
        this.dialog.showModal()
      }
    }
  }

  disconnect() {
    this.dialog.removeEventListener("cancel", this.onCancel)
  }

  open(event) {
    event?.preventDefault()
    this.dialog.showModal()
  }

  close(event) {
    event?.preventDefault()
    this.dialog.close()
  }

  backdrop(event) {
    if (!this.dismissableValue) return
    if (event.target === this.dialog) this.dialog.close()
  }

  get dialog() {
    if (this.hasPanelTarget) return this.panelTarget
    return this.element.tagName === "DIALOG" ? this.element : this.element.querySelector("dialog")
  }
}
