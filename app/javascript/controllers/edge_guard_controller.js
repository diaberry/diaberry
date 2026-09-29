import { Controller } from "@hotwired/stimulus"

// The strip that keeps iOS 26's edge blur off the header (app.css,
// `.edge-guard`), kept only while the header is on screen. Past it the strip
// goes and the blur comes back, which is what scrolling content should wear:
// the soft fade under the clock, not a hard paper edge.
//
// The header's own bottom is the line, measured on each pass because a flash
// or a status line above it can move it. A page with no header — onboarding —
// keeps the strip over its first screenful's worth of the same.
const FALLBACK = 80

export default class extends Controller {
  connect() {
    this.moved = () => this.update()
    window.addEventListener("scroll", this.moved, { passive: true })
    this.update()
  }

  disconnect() {
    window.removeEventListener("scroll", this.moved)
  }

  update() {
    const header = document.querySelector(".app-header")
    const line = header ? header.getBoundingClientRect().bottom + window.scrollY : FALLBACK
    this.element.hidden = window.scrollY > line
  }
}
