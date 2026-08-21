import { Controller } from "@hotwired/stimulus"

// A panel opened from somewhere else on the page — the report builder's "Select
// what is included", where the prototype puts the toggle in the heading row and
// the panel below the presets.
export default class extends Controller {
  static targets = ["panel", "toggle"]
  static values = { openLabel: String, closeLabel: String }

  toggle(event) {
    event?.preventDefault()
    const opening = this.panelTarget.hidden
    this.panelTarget.hidden = !opening
    this.toggleTarget.setAttribute("aria-expanded", String(opening))
    this.toggleTarget.textContent = opening ? this.closeLabelValue : this.openLabelValue
  }
}
