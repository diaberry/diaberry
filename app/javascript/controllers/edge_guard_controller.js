import { Controller } from "@hotwired/stimulus"

// The strip that keeps iOS 26's edge blur off the header (app.css,
// `.edge-guard`), kept only while the page is at the top. The blur is a problem
// at rest, where it sits over the header's pill and avatar. Once the page moves,
// content sliding under the clock fading the way iOS fades it is what every app
// on the phone does, and it is what the strip would otherwise cut off: kept
// until the header had left the screen, the header slid up under an opaque edge
// and was sliced by it.
//
// A couple of pixels, not none: a tap that nudges the page by one should not
// flash the blur on. A pull down past the top is a negative scroll, so the strip
// stays for the bounce, and comes back when the page does.
const AT_REST = 2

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
    this.element.hidden = window.scrollY > AT_REST
  }
}
