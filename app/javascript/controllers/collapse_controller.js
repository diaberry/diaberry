import { Controller } from "@hotwired/stimulus"

// The rail's Time in range tile: a big number, or the five-row breakdown.
export default class extends Controller {
  static targets = ["collapsed", "expanded", "caret"]

  toggle() {
    const open = this.collapsedTarget.hidden
    this.collapsedTarget.hidden = !open
    this.expandedTarget.hidden = open
    this.element.setAttribute("aria-expanded", String(!open))
    if (this.hasCaretTarget) this.caretTarget.textContent = open ? "⌄" : "⌃"
  }
}
