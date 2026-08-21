import { Controller } from "@hotwired/stimulus"

// Hovering a day in the period dialog shows what picking it would cover: the
// window's own length, starting there. The prototype holds a hoverEnd in its
// state and tints every cell in [hover, hover + span); here it is a class on
// the cells that follow the one under the pointer.
export default class extends Controller {
  static values = { span: Number }

  preview(event) {
    const start = event.target.closest("a")
    if (!start || !this.element.contains(start)) return

    const cells = this.cells
    const from = cells.indexOf(start)
    if (from < 0) return

    this.clear()
    // Days past today are in the range even though they cannot start one, which
    // is why this walks every cell and not only the links.
    cells.slice(from, from + this.spanValue).forEach((cell) => cell.classList.add("is-preview"))
  }

  clear() {
    this.element.querySelectorAll(".is-preview").forEach((cell) => cell.classList.remove("is-preview"))
  }

  get cells() {
    return [...this.element.querySelectorAll("a, button")]
  }
}
