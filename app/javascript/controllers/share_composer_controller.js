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
  static targets = ["name", "preview", "submit", "photo", "clear", "picture", "note"]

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

  // A chosen photo takes the circle's place at once, read from the file in the
  // browser — a data: URL, which the page's CSP already admits for images — so
  // there is nothing to fetch and nothing saved until Make a link. Cancel is a
  // link away from the form, and the picture goes with it (SPEC §8.9).
  //
  // Whatever was picked is drawn, without asking the browser what it is
  // first. `file.type` is the OS guessing from the extension, and it is the
  // empty string for anything the OS has no mapping for — so a gate on it
  // refused to preview pictures the server saves happily, and the circle then
  // filled in only after Make a link. That is the old "photo only shows after
  // Make a link" bug over again, from the other end, and it reads the same way:
  // as if choosing the file had not gone through. The image itself is the
  // only honest test of an image, so the fallback is `onerror` rather than a
  // guess made in advance.
  chose() {
    const file = this.photoTarget.files[0]
    if (this.hasClearTarget) this.clearTarget.hidden = file === undefined
    if (!this.hasPictureTarget) return
    if (file === undefined) return this.hidePicture()

    const reader = new FileReader()
    reader.onload = () => this.showPicture(reader.result)
    reader.onerror = () => this.cannotPreview()
    reader.readAsDataURL(file)
  }

  clearPhoto() {
    this.photoTarget.value = ""
    this.chose()
  }

  showPicture(source) {
    // Before the src, or a picture that fails on the first line never reports
    // it: the handler has to be there when the browser starts decoding.
    this.pictureTarget.onerror = () => this.cannotPreview()
    this.pictureTarget.src = source
    this.pictureTarget.hidden = false
    if (this.hasPreviewTarget) this.previewTarget.hidden = true
    this.showNote(false)
  }

  hidePicture() {
    this.pictureTarget.onerror = null
    this.pictureTarget.removeAttribute("src")
    this.pictureTarget.hidden = true
    if (this.hasPreviewTarget) this.previewTarget.hidden = false
    this.showNote(false)
  }

  // The file is chosen and it will be sent; this browser simply cannot draw
  // it — a phone's HEIC decodes in Safari and not in Chrome. Saying so is the
  // point: an empty circle beside a Remove button is the app looking like it
  // lost the picture.
  cannotPreview() {
    this.hidePicture()
    this.showNote(true)
  }

  showNote(shown) {
    if (this.hasNoteTarget) this.noteTarget.hidden = !shown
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
