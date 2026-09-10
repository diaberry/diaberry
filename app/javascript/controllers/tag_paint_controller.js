import { Controller } from "@hotwired/stimulus"
import { Panel } from "controllers/fold"

// Tagging many days at once. Arm one or more tags, then click a day to toggle
// them, or press and drag to add them across a run of days. Dragging only ever
// adds, so a slip of the hand cannot strip a fortnight of tags (SPEC §8.2 item 4).
//
// Requests go one day at a time and each completes on its own; the server
// answers with a Turbo Stream that replaces just that cell.
const ADD = "post"
const TOGGLE = "toggle"

export default class extends Controller {
  static targets = ["panel", "arm", "cell", "hint", "pen"]
  static values = {
    createUrl: String,
    destroyUrl: String,
    armedHint: { type: String, default: "Click or drag across days. Click again to take off." },
    emptyHint: { type: String, default: "Pick one or more tags." }
  }

  connect() {
    // The tray grows in and collapses out, like everything else that opens on
    // the app (SPEC §8.2 item 4).
    this.tray = new Panel(this.panelTarget)
    this.armed = new Set()
    this.dragging = false
    this.painted = new Set()
    this.onRelease = () => { this.dragging = false; this.painted.clear() }
    window.addEventListener("pointerup", this.onRelease)
    window.addEventListener("pointercancel", this.onRelease)
  }

  disconnect() {
    window.removeEventListener("pointerup", this.onRelease)
    window.removeEventListener("pointercancel", this.onRelease)
  }

  // ---- the panel --------------------------------------------------------

  toggle(event) {
    event?.preventDefault()
    this.tray.shut ? this.open() : this.exit()
  }

  open() {
    this.tray.open()
    this.penTarget?.setAttribute("aria-pressed", "true")
  }

  // The tags are disarmed at the press, not when the collapse finishes: the
  // tray is still on screen for those few frames and must not still paint.
  exit(event) {
    event?.preventDefault()
    this.tray.close()
    this.penTarget?.setAttribute("aria-pressed", "false")
    this.armed.clear()
    this.armTargets.forEach((button) => button.setAttribute("aria-pressed", "false"))
    this.reflect()
  }

  arm(event) {
    const button = event.currentTarget
    const id = button.dataset.tagId
    if (this.armed.has(id)) {
      this.armed.delete(id)
      button.setAttribute("aria-pressed", "false")
    } else {
      this.armed.add(id)
      button.setAttribute("aria-pressed", "true")
    }
    this.reflect()
  }

  reflect() {
    const active = this.armed.size > 0
    this.element.classList.toggle("is-painting", active)
    if (this.hasHintTarget) {
      this.hintTarget.textContent = active ? this.armedHintValue : this.emptyHintValue
    }
  }

  // ---- painting ---------------------------------------------------------

  // The drag has to begin on the press, not the click: a click fires on
  // release, and by then the pointer is on the last cell of the run.
  paintStart(event) {
    if (this.armed.size === 0) return // not armed: the cell's own link wins

    event.preventDefault()

    const day = event.currentTarget.dataset.day
    if (!day) return

    this.dragging = true
    this.painted.add(day)
    this.apply(day, TOGGLE, event.currentTarget)
  }

  // Swallows the click that follows the press, so the cell's link stays put.
  paintCell(event) {
    if (this.armed.size === 0) return
    event.preventDefault()
    event.stopPropagation()
  }

  // Dragging across cells adds, never removes.
  paintOver(event) {
    if (this.armed.size === 0 || !this.dragging) return

    const day = event.currentTarget.dataset.day
    if (!day || this.painted.has(day)) return

    this.painted.add(day)
    this.apply(day, ADD, event.currentTarget)
  }

  // `toggle` looks at what the cell already shows, so a second click takes the
  // armed tags back off.
  apply(day, mode, cell) {
    const present = this.tagsOn(cell)
    const ids = [...this.armed]
    const allPresent = ids.every((id) => present.has(id))
    const removing = mode === TOGGLE && allPresent

    this.send(removing ? this.destroyUrlValue : this.createUrlValue,
              removing ? "delete" : "post", day, ids)
  }

  tagsOn(cell) {
    const pressed = cell.querySelectorAll("[data-tag-id][aria-pressed=true]")
    return new Set([...pressed].map((node) => node.dataset.tagId))
  }

  async send(url, method, day, ids) {
    const body = new FormData()
    body.append("day", day)
    ids.forEach((id) => body.append("tag_ids[]", id))
    body.append("_method", method)

    try {
      const response = await fetch(url, {
        method: "POST",
        headers: {
          Accept: "text/vnd.turbo-stream.html",
          "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content || ""
        },
        body
      })
      if (!response.ok) return
      window.Turbo?.renderStreamMessage(await response.text())
    } catch (error) {
      // A day that fails to save simply stays as it was.
    }
  }
}
