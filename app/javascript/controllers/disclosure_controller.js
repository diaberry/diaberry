import { Controller } from "@hotwired/stimulus"
import { Panel } from "controllers/fold"

// A panel opened by a toggle somewhere else on the page: the desk's last visit
// (§8.5), Manage under "Where my data comes from" (§8.8.4), and a share row's
// ✕ (§8.9).
//
// `swap` is for the case where the panel does not open *under* what it belongs
// to but *instead of* it: a share row's ✕ puts a question where the row's own
// buttons were, and Cancel puts them back (§8.9). That one does not fold — see
// the value below.
export default class extends Controller {
  static targets = ["panel", "toggle", "swap"]
  // `fold` is opt-in: a panel that opens *instead of* something else swaps two
  // things of about the same height, and animating that reads as a stutter
  // rather than an opening.
  static values = { openLabel: String, closeLabel: String, fold: Boolean }

  connect() {
    if (this.hasPanelTarget) this.box = new Panel(this.panelTarget)
  }

  toggle(event) {
    event?.preventDefault()
    const opening = this.foldValue ? this.box.shut : this.panelTarget.hidden

    if (!this.foldValue) this.panelTarget.hidden = !opening
    else if (opening) this.box.open()
    else this.box.close()

    this.swapTargets.forEach((group) => { group.hidden = opening })
    this.toggleTarget.setAttribute("aria-expanded", String(opening))

    // Only where the toggle is a word. A toggle that is a glyph declares no
    // labels, and this used to write the empty default over it — one click on a
    // share row's ✕ erased the ✕, and Cancel wrote the same nothing back, so
    // the row lost its cross until the page was reloaded.
    if (this.hasOpenLabelValue && this.hasCloseLabelValue) {
      this.toggleTarget.textContent = opening ? this.closeLabelValue : this.openLabelValue
    }
  }
}
