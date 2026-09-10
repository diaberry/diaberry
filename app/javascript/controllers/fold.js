// The one height animation, shared by everything on the app that opens and
// shuts: the Therapy sheet's sections (§8.11.2), the report builder's "Select
// what is included" (§8.7) and the appointment desk's "See what I noted"
// (§8.5).
//
// Not a controller — a controller cannot be two things at once, and each of
// those three has its own idea of what a press means. This is only the moving
// part they agree on.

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
  const ends = (value) => [ from === 0 ? "0px" : value, to === 0 ? "0px" : value ]

  element.classList.add(CLIP)

  return element.animate({
    height: [ `${from}px`, `${to}px` ],
    paddingTop: ends(style.paddingTop),
    paddingBottom: ends(style.paddingBottom),
    marginTop: ends(style.marginTop),
    marginBottom: ends(style.marginBottom),
    borderTopWidth: ends(style.borderTopWidth),
    borderBottomWidth: ends(style.borderBottomWidth)
  }, { duration: FOLD_MS, easing: EASING, ...options })
}

export function unfold(element) {
  element?.classList?.remove(CLIP)
}

// The CSS animations answer this on their own; a scripted one has to ask.
export function reducedMotion() {
  return window.matchMedia("(prefers-reduced-motion: reduce)").matches
}
