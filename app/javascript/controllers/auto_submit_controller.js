import { Controller } from "@hotwired/stimulus"

// Submits the surrounding form when a control changes: unit choices, report
// toggles, the export span, the avatar file input.
export default class extends Controller {
  submit(event) {
    const form = event.target.form || this.element.closest("form")
    if (form) form.requestSubmit()
  }
}
