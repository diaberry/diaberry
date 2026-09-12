import { Controller } from "@hotwired/stimulus"

// Nothing transitions while the viewport is changing size (SPEC §7.3).
//
// A browser zoom is a resize, and a resize moves the whole page under a pointer
// that has not moved: the row that was hovered is somewhere else now, the row
// that is under the pointer now was not before, and both of their background
// transitions start in the same frame — while the browser scales the old raster
// over the top of the layout it has not finished redoing. What you see is two
// rows lit at once, at two different widths, for a few frames (the maintainer's
// screenshot: "when you zoom out card is stuck for like a few ms").
//
// The stale frame is the browser's own and there is nothing to be done about
// it. The half-finished transitions are ours, and they are what makes it look
// broken rather than merely slow — so they are off until a tenth of a second
// after the viewport stops moving.
//
// **Transitions only.** A fold is a scripted animation (`controllers/fold`),
// and a fold is mid-gesture, not mid-reflow: stopping one because the window
// was nudged would be the bug this exists to prevent, wearing a different hat.
const CALM_MS = 120
const STILL = "is-resizing"

export default class extends Controller {
  connect() {
    this.moved = () => this.hold()
    window.addEventListener("resize", this.moved, { passive: true })
  }

  disconnect() {
    window.removeEventListener("resize", this.moved)
    this.release()
  }

  hold() {
    document.documentElement.classList.add(STILL)
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.release(), CALM_MS)
  }

  release() {
    clearTimeout(this.timer)
    document.documentElement.classList.remove(STILL)
  }
}
