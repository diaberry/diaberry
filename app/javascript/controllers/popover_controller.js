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
    this.keepOnScreen()
    this.trigger?.setAttribute("aria-expanded", "true")
  }

  // A panel anchored to a chip in the middle of a phone's row runs off the side
  // of the screen. Slid back just far enough to sit inside it, with a margin.
  // Its own width and centre are used rather than its box, which the opening
  // animation is still scaling.
  keepOnScreen() {
    const panel = this.panelTarget
    panel.style.marginLeft = ""

    const box = panel.getBoundingClientRect()
    const width = panel.offsetWidth
    const left = (box.left + box.right) / 2 - width / 2
    const edge = 12
    const room = document.documentElement.clientWidth

    let shift = 0
    if (left + width > room - edge) shift = room - edge - (left + width)
    if (left + shift < edge) shift = edge - left
    if (shift) panel.style.marginLeft = `${Math.round(shift)}px`
  }

  // A day in the diary without a tag has nothing to open, and no panel.
  hide() {
    if (!this.hasPanelTarget || this.panelTarget.hidden) return
    this.panelTarget.hidden = true
    this.trigger?.setAttribute("aria-expanded", "false")
  }

  get trigger() {
    return this.element.querySelector("[aria-expanded]")
  }
}
