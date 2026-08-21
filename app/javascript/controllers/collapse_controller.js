import { Controller } from "@hotwired/stimulus"

// The rail's Time in range tile: a big number, or the five-row breakdown.
export default class extends Controller {
  static targets = ["collapsed", "expanded", "caret", "toggle"]

  toggle(event) {
    // A delta chip inside the tile has its own job; it does not collapse it.
    if (event?.target?.closest(".rail-chip")) return

    const open = this.collapsedTarget.hidden
    this.collapsedTarget.hidden = !open
    this.expandedTarget.hidden = open
    if (this.hasToggleTarget) this.toggleTarget.setAttribute("aria-expanded", String(!open))
    if (this.hasCaretTarget) // ▾ / ▴, the glyphs the prototype uses.
    this.caretTarget.textContent = open ? "▾" : "▴"
  }
}
