import { Controller } from "@hotwired/stimulus"

// Keeps the cursor in a field whose own surroundings are replaced when it
// submits (SPEC §8.5).
//
// Adding a question replaces the whole `#questions` block by turbo stream, and
// the field that was typed into is inside it — so the cursor landed on `body`,
// and the next question went nowhere. Pressing Enter looked like it did
// nothing at all, which is how it was reported ("ENTER doesnt add it, I have to
// click Add"): Enter had worked, and the typing after it had not.
//
// The flag lives on the document element because everything else here is about
// to be thrown away and rendered again.
export default class extends Controller {
  static targets = [ "field" ]

  submitted() {
    document.documentElement.dataset.refocus = "1"
  }

  connect() {
    if (document.documentElement.dataset.refocus !== "1") return
    delete document.documentElement.dataset.refocus

    if (this.hasFieldTarget) this.fieldTarget.focus()
  }
}
