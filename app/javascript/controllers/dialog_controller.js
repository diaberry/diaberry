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

    // A page that morphs patches this element instead of replacing it, and a
    // modal left in the browser's top layer keeps the rest of the document
    // inert — the page looks normal and nothing on it can be clicked. So a
    // render closes it first, which is what a full replacement always did
    // (SPEC §8.8). Frame renders are not this event, and the live refresh skips
    // a tick while a dialog is open, so neither disturbs one.
    this.onRender = () => { if (this.dialog.open) this.dialog.close() }
    document.addEventListener("turbo:before-render", this.onRender)

    // A dialog the server sent open is not modal until it is shown as one. And
    // a morph does not reconnect this controller: the render above closed the
    // dialog, the morph patched the server's `open` back onto it, and it sat in
    // the page instead of on top of it. So after every render, however it
    // patched, a dialog that is open but not modal is shown properly.
    this.onRendered = () => this.showAsModal()
    document.addEventListener("turbo:render", this.onRendered)
    this.showAsModal()
  }

  showAsModal() {
    const dialog = this.dialog
    if (!dialog?.open || dialog.matches(":modal") || typeof dialog.showModal !== "function") return
    dialog.close()
    dialog.showModal()
  }

  disconnect() {
    this.dialog.removeEventListener("cancel", this.onCancel)
    document.removeEventListener("turbo:before-render", this.onRender)
    document.removeEventListener("turbo:render", this.onRendered)
    // A frame render can take an open dialog out of the document — the share
    // panel is rendered inside its section's frame (SPEC §8.9) — and a modal
    // removed rather than closed is a top-layer entry the browser was never
    // told about.
    if (this.dialog.open) this.dialog.close()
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
