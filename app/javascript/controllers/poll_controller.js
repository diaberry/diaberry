import { Controller } from "@hotwired/stimulus"

// Reloads the page on a slow interval while a first import is running, then
// stops as soon as the panel it lives in is gone.
export default class extends Controller {
  static values = { interval: { type: Number, default: 3000 }, url: String }

  connect() {
    this.timer = setInterval(() => {
      const target = this.urlValue || window.location.href
      if (window.Turbo) window.Turbo.visit(target, { action: "replace" })
      else window.location.replace(target)
    }, this.intervalValue)
  }

  disconnect() {
    if (this.timer) clearInterval(this.timer)
  }
}
