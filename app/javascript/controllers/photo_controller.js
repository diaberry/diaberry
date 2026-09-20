import { Controller } from "@hotwired/stimulus"

// A photo that never arrives leaves the initials showing rather than the
// browser's broken-image box. The letters are already underneath it in the
// markup, so hiding the img is the whole of it — nothing is fetched and
// nothing is drawn (SPEC §7.1).
export default class extends Controller {
  // An image can fail before Stimulus reaches it: a cached 404 answers at once
  // and `error` has fired by the time this connects. A finished image with no
  // width of its own is one that failed.
  connect() {
    if (this.element.complete && this.element.naturalWidth === 0) this.failed()
  }

  failed() {
    this.element.hidden = true
  }
}
