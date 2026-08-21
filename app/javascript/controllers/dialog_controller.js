import { Controller } from "@hotwired/stimulus"

// Opens and closes a <dialog>: backdrop click and Escape both close it, unless
// the dialog is one the user must answer.
export default class extends Controller {
  static values = { dismissable: { type: Boolean, default: true } }

  connect() {
    if (this.element.open && !this.element.hasAttribute("data-modal-shown")) {
      this.element.setAttribute("data-modal-shown", "true")
      if (typeof this.element.showModal === "function") {
        this.element.close()
        this.element.showModal()
      }
    }
    this.onCancel = (event) => { if (!this.dismissableValue) event.preventDefault() }
    this.element.addEventListener("cancel", this.onCancel)
  }

  disconnect() {
    this.element.removeEventListener("cancel", this.onCancel)
  }

  open(event) {
    event?.preventDefault()
    this.element.showModal()
  }

  close(event) {
    event?.preventDefault()
    this.element.close()
  }

  backdrop(event) {
    if (!this.dismissableValue) return
    if (event.target === this.element) this.element.close()
  }
}
