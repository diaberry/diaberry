import { Controller } from "@hotwired/stimulus"

// A panel opened from somewhere else on the page — the report builder's "Select
// what is included", where the design puts the toggle in the heading row and
// the panel below the presets.
//
// `swap` is for the case where the panel does not open *under* what it belongs
// to but *instead of* it: a share row's ✕ puts a question where the row's own
// buttons were, and Cancel puts them back (SPEC §8.9).
export default class extends Controller {
  static targets = ["panel", "toggle", "swap"]
  static values = { openLabel: String, closeLabel: String }

  toggle(event) {
    event?.preventDefault()
    const opening = this.panelTarget.hidden
    this.panelTarget.hidden = !opening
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
