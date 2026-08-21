import { Controller } from "@hotwired/stimulus"

// Fills a hidden field with the browser's IANA timezone, which is what decides
// where one day ends and the next begins (PLAN §4.4).
export default class extends Controller {
  static targets = ["field"]

  connect() {
    const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
    this.fieldTargets.forEach((field) => { field.value = zone || "UTC" })
  }
}
