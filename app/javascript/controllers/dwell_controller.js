import { Controller } from "@hotwired/stimulus"

// A tooltip that waits half a second before believing you meant it, so a
// pointer crossing the avatar on its way somewhere else opens nothing
// (SPEC §7.2). Reads its sentence from a data attribute and fetches nothing.
//
// No touch handling on purpose: on a phone the avatar is a link to the profile,
// and a tap that opened a tooltip instead would be a tap that did the wrong
// thing.
export default class extends Controller {
  static targets = ["popover"]
  static values = { text: String, delayMs: { type: Number, default: 500 } }

  enter() {
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.show(), this.delayMsValue)
  }

  leave() {
    clearTimeout(this.timer)
    if (this.hasPopoverTarget) this.popoverTarget.hidden = true
  }

  show() {
    if (this.hasPopoverTarget) this.popoverTarget.hidden = false
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
