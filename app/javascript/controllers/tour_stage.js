import { install } from "controllers/tour_fakes"

// The tour's screen (SPEC §8.13): everything that touches the saved copy inside
// the frame. The cursor and the cards live on the host page; this is the one
// place that reaches across, so that what the cursor does to the copy goes
// through a few doors. Nobody else touches the copy: the screen stays locked.
//
// A copy is a real page run by the app's own front end, so the example works the
// way the app does: a hover reads, a dialog opens, a tray folds. What it must
// not do is write, and it cannot (the page's policy refuses a form and a fetch);
// `tour_fakes` makes what the example does *look* done instead.
//
// It never makes markup of its own. It finds what the generator marked with
// `data-tour="…"`, moves it, shows it, and clones what a screen carries in a
// `<template data-tour-template="…">`.
export default class Stage {
  // `screens` is every screen's address by name, as the server drew them;
  // `refused` is told when the cursor presses something the example does not do
  // (the tour gives it nothing to say: that is a script's bug, not a person's).
  constructor(frame, { screens, refused }) {
    this.frame = frame
    this.screens = screens
    this.refused = refused
    // Where a press on a marked thing may lead, by its name: set per step.
    this.hops = {}
    this.hovered = []
    this.waiting = null
  }

  get document() {
    try {
      return this.frame.contentDocument
    } catch {
      return null
    }
  }

  get window() {
    return this.document?.defaultView
  }

  // ---- the way in --------------------------------------------------------------------------

  // Shows the screen at `address`. Resolves when it has arrived and is ready to
  // be driven (the guards on, the hover rules mirrored), or when something else
  // has been asked for since, which is then what the caller finds.
  open(address) {
    this.hovered = []
    return new Promise((resolve) => {
      const arrived = () => {
        this.frame.removeEventListener("load", arrived)
        this.#arrive()
        resolve()
      }
      this.frame.addEventListener("load", arrived)
      this.frame.src = address
    })
  }

  // Another of the screens, by name. What presses a link to one (Save in the
  // period box) does not wait for it; whoever is playing waits on `settled`.
  go(name) {
    const address = this.screens[name]
    if (!address) return Promise.resolve()

    this.waiting = this.open(address).finally(() => (this.waiting = null))
    return this.waiting
  }

  // Resolves when no screen is on its way.
  settled() {
    return this.waiting || Promise.resolve()
  }

  // Which screen this is, by name.
  get name() {
    const path = this.window?.location.pathname || ""
    return path.split("/").pop()
  }

  close() {
    this.hovered = []
    this.waiting = null
  }

  #arrive() {
    const doc = this.document
    if (!doc) return

    mirrorHover(doc)
    install(this, doc)
    stubClipboard(doc.defaultView)
  }

  // ---- finding things ----------------------------------------------------------------------

  find(name) {
    return this.document?.querySelector(`[data-tour~="${name}"]`)
  }

  all(name) {
    return [ ...(this.document?.querySelectorAll(`[data-tour~="${name}"]`) || []) ]
  }

  // What a screen carries to copy, with its placeholders filled in from `words`
  // (`__TOUR_TAG__` takes `words.TAG`), or null when this screen has none.
  copy(name, words = {}) {
    const template = this.document?.querySelector(`template[data-tour-template="${name}"]`)
    if (!template) return null

    const fragment = template.content.cloneNode(true)
    const fill = (text) => text.replace(/__TOUR_([A-Z]+)__/g, (all, key) => words[key] ?? all)
    const walker = this.document.createTreeWalker(fragment, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT)
    for (let node = walker.nextNode(); node; node = walker.nextNode()) {
      if (node.nodeType === Node.TEXT_NODE) {
        node.nodeValue = fill(node.nodeValue)
      } else {
        for (const attribute of node.attributes) attribute.value = fill(attribute.value)
      }
    }
    return fragment
  }

  // ---- where things are --------------------------------------------------------------------

  // A box in the host page's own coordinates, which is where the cursor lives:
  // the frame's place, plus the element's place inside it.
  box(element) {
    const frame = this.frame.getBoundingClientRect()
    const r = element.getBoundingClientRect()
    return { left: frame.left + r.left, top: frame.top + r.top, width: r.width, height: r.height }
  }

  // A point in the host page's coordinates, as the frame's own page sees it:
  // what the events sent into it are given.
  local(point) {
    const frame = this.frame.getBoundingClientRect()
    return { x: point.x - frame.left, y: point.y - frame.top }
  }

  // The middle of an element (or a point on it, as fractions) in the host page's
  // coordinates, which is where the cursor goes.
  centre(element, fx = 0.5, fy = 0.5) {
    const box = this.box(element)
    return { x: box.left + box.width * fx, y: box.top + box.height * fy }
  }

  // Whether the cursor has to bring `element` into view before it can point at it.
  offscreen(element) {
    const r = element.getBoundingClientRect()
    return r.top < 60 || r.bottom > this.window.innerHeight - 40
  }

  scrollTo(element, smooth = true) {
    element.scrollIntoView({ behavior: smooth ? "smooth" : "auto", block: "center" })
  }

  scrollToTop(smooth = true) {
    this.window?.scrollTo({ top: 0, behavior: smooth ? "smooth" : "auto" })
  }

  // ---- what the cursor does ----------------------------------------------------------------

  // A pointer over `element`: the events the page's own code listens for, and
  // the class its `:hover` rules were copied onto, because a script cannot make
  // the browser hover anything. A browser tells everything the pointer comes
  // inside of, outermost first, and the pointer then moves over the one it is
  // on; the readouts listen on the plot's surroundings, so all of it is sent.
  hover(element, point) {
    this.unhover()
    const win = this.window
    const chain = []
    for (let node = element; node; node = node.parentElement) {
      node.classList.add("is-tour-hover")
      chain.push(node)
    }
    this.hovered = chain
    for (const node of [ ...chain ].reverse()) this.#send(node, [ "pointerenter", "mouseenter" ], point, win)
    this.#send(element, [ "pointerover", "mouseover", "pointermove", "mousemove" ], point, win)
  }

  // Leaving tells the one it was on and then everything it was inside of.
  unhover() {
    const chain = this.hovered
    this.hovered = []
    chain.forEach((node) => node.classList.remove("is-tour-hover"))
    const element = chain[0]
    if (!element?.isConnected) return

    this.#send(element, [ "pointerout", "mouseout" ], null, this.window)
    for (const node of chain) this.#send(node, [ "pointerleave", "mouseleave" ], null, this.window)
  }

  // The pointer moves to another point on what it is already over (the readouts
  // follow the pointer along a plot).
  move(element, point) {
    this.#send(element, [ "pointermove", "mousemove" ], point, this.window)
  }

  // A press and a release on `element`, as a hand makes them. A click is `click`.
  press(element, point) {
    const win = this.window
    this.#send(element, [ "pointerdown", "mousedown" ], point, win, 1)
    this.#send(element, [ "pointerup", "mouseup" ], point, win, 0)
  }

  click(element) {
    element.click()
    if (element.matches?.("input, textarea")) element.focus()
  }

  // Text in a field, as typing leaves it: the value, and the event the page's own
  // code hears it by (the create card's hint goes when the field has words).
  fill(element, text) {
    element.value = text
    element.dispatchEvent(new this.window.InputEvent("input", { bubbles: true, data: text }))
  }

  #send(element, names, point, win, buttons = 0) {
    for (const name of names) {
      const Event = name.startsWith("pointer") ? win.PointerEvent : win.MouseEvent
      const options = {
        bubbles: !/enter$|leave$/.test(name), cancelable: true, view: win,
        clientX: point?.x ?? 0, clientY: point?.y ?? 0, button: 0, buttons
      }
      if (Event === win.PointerEvent) Object.assign(options, { pointerType: "mouse", isPrimary: true, pointerId: 1 })
      try {
        element.dispatchEvent(new Event(name, options))
      } catch {
        // A page that has gone away between the moment and the event has nothing to hear it.
      }
    }
  }
}

// The Diary's quick look, and a good many other things, are plain `:hover` rules,
// and a script cannot make the browser hover anything. So every rule that says
// `:hover` is copied, in the frame, onto an `.is-tour-hover` class, which the
// cursor puts on what it points at and what it is inside. The copy is a
// stylesheet built in the frame (allowed by its policy; an inline one would not
// be), added to the page's own, so the page still looks as it does.
function mirrorHover(doc) {
  let css = ""
  for (const sheet of doc.styleSheets) {
    try {
      css += mirrored(sheet.cssRules)
    } catch {
      // A sheet from elsewhere cannot be read; none of the app's are.
    }
  }
  if (!css) return

  const win = doc.defaultView
  const copy = new win.CSSStyleSheet()
  copy.replaceSync(css)
  doc.adoptedStyleSheets = [ ...doc.adoptedStyleSheets, copy ]
}

function mirrored(rules) {
  let css = ""
  for (const rule of rules) {
    if (rule.selectorText != null) {
      if (rule.selectorText.includes(":hover")) css += rule.cssText.replaceAll(":hover", ".is-tour-hover")
    } else if (rule.conditionText != null && rule.cssRules) {
      const inner = mirrored(rule.cssRules)
      if (inner) css += `${rule.cssText.slice(0, rule.cssText.indexOf("{"))}{${inner}}`
    }
  }
  return css
}

// A Copy in the example says it copied, and puts nothing on the person's clipboard:
// an address that belongs to no share is not something to leave there.
function stubClipboard(win) {
  try {
    Object.defineProperty(win.navigator, "clipboard", { configurable: true, value: { writeText: () => Promise.resolve() } })
  } catch {
    // no clipboard to stand in for
  }
}
