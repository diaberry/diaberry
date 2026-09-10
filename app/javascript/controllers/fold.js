// The one height animation, shared by everything on the app that opens and
// shuts: the Therapy sheet's sections (§8.11.2), the report builder's "Select
// what is included" (§8.7), the appointment desk's "See what I noted" (§8.5),
// Manage under "Where my data comes from" (§8.8.4) and the diary's tag tray
// (§8.2 item 4).
//
// Not a controller — a controller cannot be two things at once, and each of
// those has its own idea of what a press means. This is only the moving part
// they agree on.

// --dur-slow, and the curve the rail tile's fold is timed on. Numbers here
// because an animation cannot read a custom property.
export const FOLD_MS = 280
export const EASING = "cubic-bezier(.22,.61,.36,1)"

// While a box is travelling: clipped by the height it is passing through, and
// its children pinned at their own size. A flex column told to be nothing tall
// does not clip what is inside it — it squashes it (SPEC §8.11.2).
export const CLIP = "is-fold-clip"

// Animates a box between two heights. Everything that stands between its
// content and nothing goes with it: **padding, margin and border**. Boxes here
// are `border-box`, so a height of zero still leaves all three, and the last
// stretch closes in one frame — measured at 34px on a section of the Therapy
// sheet, 25 on the desk's last visit.
//
// Read off the element rather than written down anywhere, so a panel whose
// spacing changes in CSS does not need this to be edited too.
export function fold(element, from, to, options = {}) {
  const style = getComputedStyle(element)
  const ends = (value, nothing = "0px") =>
    [ from === 0 ? nothing : value, to === 0 ? nothing : value ]

  element.classList.add(CLIP)

  return element.animate({
    height: [ `${from}px`, `${to}px` ],
    paddingTop: ends(style.paddingTop),
    paddingBottom: ends(style.paddingBottom),
    marginTop: ends(style.marginTop),
    marginBottom: ends(style.marginBottom),
    borderTopWidth: ends(style.borderTopWidth),
    borderBottomWidth: ends(style.borderBottomWidth),
    // Faint while it is half-drawn. A box growing from nothing has to clip what
    // is arriving — that is what a reveal is — and the last row in the panel
    // therefore spends about a tenth of a second sliced by the growing edge
    // (user report: "when i expand the options get cut in the top percentile... for
    // a bit a few miliseconds"). It cannot be avoided, but it can be quiet: at
    // the moment the edge is halfway through a line of text the panel is at
    // about a third of its opacity, which reads as arriving rather than as cut.
    // Only where one end is nothing — the frame's own fold, between two real
    // heights, does not fade at all.
    opacity: ends("1", "0")
  }, { duration: FOLD_MS, easing: EASING, ...options })
}

export function unfold(element) {
  element?.classList?.remove(CLIP)
}

// The CSS animations answer this on their own; a scripted one has to ask.
export function reducedMotion() {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches
}

// A panel that is `hidden` when shut and in the document either way — the three
// client-side ones. Both directions animate: nothing here is server-rendered,
// so closing simply keeps the panel in the flow until it has finished going.
//
// Owned by a controller rather than free functions because the state matters:
// a press *during* a collapse is asking for the panel back, and the panel has
// to look shut to that press even though it is still on screen.
export class Panel {
  constructor(element) {
    this.element = element
  }

  get shut() {
    return this.element.hidden || Boolean(this.closing)
  }

  open() {
    // From wherever it is, not from nothing: halfway shut is where a press
    // inside a collapse finds it.
    const from = this.element.getBoundingClientRect().height
    this.settle(true)
    if (!this.element.animate || reducedMotion()) return

    this.animation = fold(this.element, from, this.element.getBoundingClientRect().height)
    this.animation.finished.then(() => this.settle(true), () => {})
  }

  close() {
    const from = this.element.getBoundingClientRect().height
    this.settle(false)
    if (!from || !this.element.animate || reducedMotion()) return

    // Back in the flow for the length of the collapse. `settle` has already
    // hidden it, so this is the one frame where the two disagree — and nothing
    // is painted between them.
    this.element.hidden = false
    this.closing = this.animation = fold(this.element, from, 0, { fill: "forwards" })
    this.closing.finished.then(() => this.settle(false), () => {})
  }

  // Where every fold ends, and where one interrupted halfway is put: the panel
  // showing or not on its own terms, with nothing clipping it or holding it.
  settle(open) {
    this.animation?.cancel()
    this.animation = this.closing = null
    unfold(this.element)
    this.element.hidden = !open
  }
}
