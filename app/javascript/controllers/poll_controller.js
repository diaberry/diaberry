import { Controller } from "@hotwired/stimulus"

// Asks again on a slow interval while something is on its way — an import
// running, a first upload that has not landed — and stops as soon as the panel
// it lives in is gone.
//
// **A frame reloads itself; a page is visited**, and the difference is not
// cosmetic. `Turbo.visit` on a frame's own URL replaces the whole document
// with what that URL answers, and a frame's URL answers with a bare partial:
// no layout, no card, one sentence on a white page. The wizard's connect step
// did exactly that five seconds after it opened — "If the credentials are
// correct, your first reading will arrive in around 15 minutes." alone on
// `/onboarding/first_reading` (a user report) — and the setup screen, the
// last one in the wizard, was three seconds from the same thing.
export default class extends Controller {
  static values = { interval: { type: Number, default: 3000 }, url: String }

  connect() {
    this.timer = setInterval(() => this.again(), this.intervalValue)
  }

  disconnect() {
    if (this.timer) clearInterval(this.timer)
  }

  again() {
    // What a frame answered with can say it is over, and then there is nothing
    // left to ask: a restore that has finished is finished.
    if (this.element.querySelector("[data-poll-stop]")) return clearInterval(this.timer)

    if (this.element.tagName === "TURBO-FRAME") return this.element.reload()

    const target = this.urlValue || window.location.href
    if (window.Turbo) window.Turbo.visit(target, { action: "replace" })
    else window.location.replace(target)
  }
}
