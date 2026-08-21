import { Controller } from "@hotwired/stimulus"

// Saves a textarea a moment after typing stops, so a note written after a
// clinic visit is never lost to a closed tab (PLAN §8.5).
export default class extends Controller {
  static targets = ["form", "status"]
  static values = { delay: { type: Number, default: 800 } }

  schedule() {
    if (this.timer) clearTimeout(this.timer)
    this.say("Saving…")
    this.timer = setTimeout(() => this.save(), this.delayValue)
  }

  async save() {
    const form = this.hasFormTarget ? this.formTarget : this.element
    try {
      const response = await fetch(form.action, {
        method: "PATCH",
        headers: {
          Accept: "text/vnd.turbo-stream.html",
          "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content || ""
        },
        body: new FormData(form)
      })
      this.say(response.ok ? "Saved." : "Not saved — try again.")
    } catch (error) {
      this.say("Not saved — try again.")
    }
  }

  say(message) {
    if (this.hasStatusTarget) this.statusTarget.textContent = message
  }

  disconnect() {
    if (this.timer) clearTimeout(this.timer)
  }
}
