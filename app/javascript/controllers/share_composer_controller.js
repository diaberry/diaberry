import { Controller } from "@hotwired/stimulus"

// The one small control the sharing composer needs (SPEC §7.3). Reads its own
// form and fetches nothing.
//
// The initials preview is a twin of `Avatar` in Ruby, twenty lines of it, so
// the circle fills in as you type rather than after a round trip. The two have
// to agree, and there is a test that says so.
const PALETTE = [
  "who-maroon", "who-navy", "who-orange", "who-purple", "who-red", "who-brown",
  "who-green", "who-grey", "who-teal", "who-olive", "who-plum", "who-sky"
]

export default class extends Controller {
  static targets = ["name", "preview", "submit", "photo", "clear"]

  named() {
    const name = this.nameTarget.value.trim()
    this.submitTarget.disabled = name.length === 0
    if (this.hasPreviewTarget) this.drawPreview(name)
  }

  // The field suggests the kind of name that fits the icon you picked.
  pickedIcon(event) {
    const suggestion = event.target.dataset.placeholder
    if (suggestion) this.nameTarget.placeholder = suggestion
  }

  chose() {
    if (this.hasClearTarget) this.clearTarget.hidden = this.photoTarget.files.length === 0
  }

  clearPhoto() {
    this.photoTarget.value = ""
    this.chose()
  }

  drawPreview(name) {
    const preview = this.previewTarget
    PALETTE.forEach((tone) => preview.classList.remove(tone))
    preview.textContent = initials(name)
    // The first letter, not the whole name: a hash of the string changed
    // colour under the person typing, letter by letter.
    if (name) preview.classList.add(PALETTE[hashOf(initials(name)[0]) % PALETTE.length])
  }
}

function initials(name) {
  const parts = name.split(/\s+/).filter((part) => part.length > 0)
  if (parts.length === 0) return ""
  const last = parts.length > 1 ? parts[parts.length - 1][0] : ""
  return `${parts[0][0]}${last}`.toUpperCase()
}

// The same hash as Avatar.hash_of, over the same first letter, so a name gets
// the same colour before and after it is saved.
function hashOf(name) {
  let hash = 0
  for (const character of name) hash = (hash * 31 + character.codePointAt(0)) % 9973
  return hash
}
