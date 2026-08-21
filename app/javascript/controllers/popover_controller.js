import { Controller } from "@hotwired/stimulus"

// An anchored panel: tag pickers, the month and year menus, delta explainers.
// Opens on click, closes on Escape or a click anywhere else.
export default class extends Controller {
  static targets = ["panel"]

  connect() {
    this.onOutside = (event) => {
      if (!this.element.contains(event.target)) this.hide()
    }
    this.onKey = (event) => { if (event.key === "Escape") this.hide() }
    document.addEventListener("click", this.onOutside)
    document.addEventListener("keydown", this.onKey)
  }

  disconnect() {
    document.removeEventListener("click", this.onOutside)
    document.removeEventListener("keydown", this.onKey)
  }

  toggle(event) {
    event.preventDefault()
    this.panelTarget.hidden ? this.show() : this.hide()
  }

  show() {
    this.panelTarget.hidden = false
    this.trigger?.setAttribute("aria-expanded", "true")
  }

  hide() {
    if (this.panelTarget.hidden) return
    this.panelTarget.hidden = true
    this.trigger?.setAttribute("aria-expanded", "false")
  }

  get trigger() {
    return this.element.querySelector("[aria-expanded]")
  }
}
