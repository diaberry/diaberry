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
    // Escape: always ours to handle, so it leaves by the same door as a click
    // on the backdrop.
    this.onCancel = (event) => {
      event.preventDefault()
      if (this.dismissableValue) this.dismiss()
    }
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

  // A click anywhere off the panel closes it. The <dialog> itself is never the
  // target: .dialog__wrap covers the viewport inside it, so testing for the
  // dialog element caught nothing.
  backdrop(event) {
    if (!this.dismissableValue) return
    if (event.target.closest(".dialog__panel")) return
    this.dismiss()
  }

  // Closing a dialog the server rendered open means going back to the URL
  // without it, or the query string would still say it is open. Its own close
  // link knows where that is.
  dismiss() {
    const away = this.dialog.querySelector(".dialog__close")
    if (away?.href) away.click()
    else this.dialog.close()
  }

  get dialog() {
    if (this.hasPanelTarget) return this.panelTarget
    return this.element.tagName === "DIALOG" ? this.element : this.element.querySelector("dialog")
  }
}
