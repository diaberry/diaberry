import { Controller } from "@hotwired/stimulus"

// --dur-slow, which is where the caret's turn and the bands' entrance are timed
// from too. A number here because an animation cannot read a custom property.
const FOLD_MS = 280

// The rail's Time in range tile: the big number, or the five-band breakdown.
// The caret's turn and the arriving face's entrance are CSS off `is-open`; the
// fold between the two heights is measured here, because only the browser knows
// how tall the other face is, and because a wrapper that could size itself from
// the tile would be handed the rail's slack instead (see the CSS).
export default class extends Controller {
  static targets = ["toggle", "panels", "collapsed", "expanded"]

  toggle(event) {
    // A delta chip inside the tile has its own job; it does not collapse it.
    if (event?.target?.closest(".rail-chip")) return

    this.settle()
    const open = !this.element.classList.contains("is-open")
    const from = this.panelsTarget.getBoundingClientRect().height
    const leaving = open ? this.collapsedTarget : this.expandedTarget
    const arriving = open ? this.expandedTarget : this.collapsedTarget

    arriving.hidden = false
    // Out of the flow and out of reach, so the box measures the face arriving
    // while the one leaving is still painted over it.
    leaving.classList.add("is-leaving")
    leaving.inert = true
    this.element.classList.toggle("is-open", open)
    if (this.hasToggleTarget) this.toggleTarget.setAttribute("aria-expanded", String(open))

    const to = this.panelsTarget.getBoundingClientRect().height
    if (from === to || !this.panelsTarget.animate || this.reducedMotion) return this.settle()

    this.panelsTarget.classList.add("is-folding")
    this.fold = this.panelsTarget.animate(
      { height: [ `${from}px`, `${to}px` ] },
      { duration: FOLD_MS, easing: "cubic-bezier(.22,.61,.36,1)" }
    )
    // A cancelled fold rejects, and the toggle that cancelled it has already
    // settled the tile itself.
    this.fold.finished.then(() => this.settle(), () => {})
  }

  // Where every fold ends, and where a fold interrupted halfway is put: the
  // face that is not showing is `hidden`, exactly as the server renders it.
  settle() {
    this.fold?.cancel()
    this.fold = null
    this.panelsTarget.classList.remove("is-folding")
    for (const face of [ this.collapsedTarget, this.expandedTarget ]) {
      face.classList.remove("is-leaving")
      face.inert = false
    }
    const open = this.element.classList.contains("is-open")
    this.collapsedTarget.hidden = open
    this.expandedTarget.hidden = !open
  }

  // The CSS animations answer this on their own; a scripted one has to ask.
  get reducedMotion() {
    return window.matchMedia("(prefers-reduced-motion: reduce)").matches
  }
}
