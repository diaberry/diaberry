import { Controller } from "@hotwired/stimulus"

// The two screens that show "now" — the diary and the day view — keep
// themselves current while they are open (SPEC §8.2, §8.3). Both doors land
// data every five minutes (SPEC §5.5, §5.9); a page rendered once and never
// asked again falls behind the server it is talking to.
//
// A tick is a same-URL Turbo visit, which the morph metas beside this element
// turn into a patch rather than a rebuild, and which the page's etag answers
// with a 304 when nothing moved (SPEC §11.6). Nothing here fetches or parses a
// response — the same precedent `poll_controller` set for the backfill panel,
// which stays its own controller on purpose: that one polls aggressively, always
// and even hidden, to catch the moment an import finishes. This one is polite.
//
// Polite means three things: only while the tab is visible, never in the middle
// of an interaction, and 60 seconds apart. A tick that arrives while a dialog is
// open, a field has focus or a finger is down is *skipped*, not rescheduled — the
// next one tries again, and nothing is ever yanked out from under a hand.
export default class extends Controller {
  static values = { interval: { type: Number, default: 60000 } }

  connect() {
    this.pointerDown = false
    this.onVisibility = () => this.visibilityChanged()
    this.onPointerDown = () => { this.pointerDown = true }
    this.onPointerUp = () => { this.pointerDown = false }

    document.addEventListener("visibilitychange", this.onVisibility)
    window.addEventListener("pointerdown", this.onPointerDown)
    window.addEventListener("pointerup", this.onPointerUp)
    window.addEventListener("pointercancel", this.onPointerUp)

    if (this.visible) this.start()
  }

  disconnect() {
    this.stop()
    document.removeEventListener("visibilitychange", this.onVisibility)
    window.removeEventListener("pointerdown", this.onPointerDown)
    window.removeEventListener("pointerup", this.onPointerUp)
    window.removeEventListener("pointercancel", this.onPointerUp)
  }

  // Coming back to a page that has been in the background — reopening the app on
  // a phone — refreshes at once rather than waiting out a minute of yesterday.
  visibilityChanged() {
    if (this.visible) {
      this.refresh()
      this.start()
    } else {
      this.stop()
    }
  }

  start() {
    this.stop()
    this.timer = setInterval(() => this.refresh(), this.intervalValue)
  }

  stop() {
    if (this.timer) clearInterval(this.timer)
    this.timer = null
  }

  refresh() {
    if (this.busy) return

    const url = window.location.href
    if (window.Turbo) window.Turbo.visit(url, { action: "replace" })
    else window.location.replace(url)
  }

  get visible() {
    return document.visibilityState === "visible"
  }

  // Anything that would lose its place if the page were patched underneath it:
  // an open dialog (the period picker, a delete confirm), a field being typed
  // in, or a pointer mid-drag across the calendar or a chart.
  get busy() {
    if (document.querySelector("dialog[open]")) return true
    if (this.pointerDown) return true

    const focused = document.activeElement
    if (!focused) return false
    if (focused.isContentEditable) return true

    return [ "input", "textarea", "select" ].includes(focused.tagName.toLowerCase())
  }
}
