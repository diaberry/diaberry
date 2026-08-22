import { Controller } from "@hotwired/stimulus"

// The prototype keeps its DOM between views, so switching from the diary to a
// day slides the Time in range segments to their new proportions. Every render
// here is a new element instead, so the last proportions are remembered and the
// bar starts from them — which means it animates when the numbers changed and
// sits still when they did not.
export default class extends Controller {
  static values = { key: String }

  connect() {
    // Turbo renders a cached snapshot first when you go back to a page you have
    // already seen. That preview connects this controller too, and if it is
    // allowed to remember what it is showing, the real render that follows finds
    // nothing has changed and the bar jumps. The preview neither moves nor
    // remembers; the render behind it does both.
    if (document.documentElement.hasAttribute("data-turbo-preview")) return

    const target = this.geometry
    const previous = this.remembered
    this.remember(target)

    if (!previous || previous === target) return
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return

    this.apply(previous)
    // A frame with the old geometry in place, so the change has something to
    // transition from.
    requestAnimationFrame(() => {
      this.element.classList.add("bar-svg--tween")
      requestAnimationFrame(() => this.apply(target))
    })
  }

  get rects() {
    return [...this.element.querySelectorAll("rect")]
  }

  get geometry() {
    return this.rects.map((r) => `${r.getAttribute("x")},${r.getAttribute("width")}`).join("|")
  }

  apply(geometry) {
    const parts = geometry.split("|")
    // Only when the segments still line up: a different count is a different
    // bar, and there is nothing sensible to animate from.
    if (parts.length !== this.rects.length) return
    this.rects.forEach((rect, i) => {
      const [x, width] = parts[i].split(",")
      rect.setAttribute("x", x)
      rect.setAttribute("width", width)
    })
  }

  get storageKey() {
    return `diaberry:bar:${this.keyValue}`
  }

  // sessionStorage throws outright in some contexts, and comes back empty in
  // others; either way the bar just does not animate.
  get remembered() {
    try {
      return sessionStorage.getItem(this.storageKey)
    } catch {
      return null
    }
  }

  remember(geometry) {
    try {
      sessionStorage.setItem(this.storageKey, geometry)
    } catch {
      // nothing to do: the bar renders where it belongs, it just will not move
    }
  }
}
