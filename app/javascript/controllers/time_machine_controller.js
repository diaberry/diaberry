import { Controller } from "@hotwired/stimulus"
import { reducedMotion } from "controllers/fold"

// Time machine, the last section of Patterns (SPEC §8.4.8). The server has
// drawn every year of the open tab, so choosing a year, or peeking at one, is
// moving classes and reading data attributes. A tab and a month's days are
// frames of their own.
//
// What is showing is written on the view itself (`data-year`, `data-month`), so
// a page restored from Turbo's cache comes back as it was left, and a view the
// server drew with a month open is already right.
export default class extends Controller {
  static targets = [ "view", "frame", "failed", "snail", "piece", "pill", "year", "yearLink", "arrow", "tab",
                     "strip", "stripView", "run", "monthDialog", "days" ]

  connect() {
    this.beforeCache = () => this.finishDrawing()
    document.addEventListener("turbo:before-cache", this.beforeCache)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    this.observer?.disconnect()
    this.letGo?.()
    clearTimeout(this.drawn)
    clearTimeout(this.settled)
  }

  // A view arrives with the first load and with every change of tab.
  viewTargetConnected() {
    this.peeked = this.day = this.wanted = null
    this.mended()
    this.layStrip()
    this.armDrawing()

    if (this.refocus) {
      this.tabTargets.find((tab) => tab.dataset.metric === this.refocus)?.focus({ preventScroll: true })
      this.refocus = null
    }
  }

  // ---------------------------------------------------------------- the years

  // The year names on the snail are links inside a drawing, whose `href` is not
  // a string. Turbo reads it as one and throws, so the click stops here.
  choose(event) {
    event.stopPropagation()
    if (this.elsewhere(event)) return

    event.preventDefault()
    // The click that ends a drag of the year row chooses nothing.
    if (this.dragged) return

    const { year, to } = event.currentTarget.dataset
    this.show(Number(year), to && Number(to))
  }

  ring(event) {
    const year = event.target.dataset.year
    if (year) this.show(Number(year))
  }

  // The snail keeps its three years if the chosen one is among them. An older
  // year ends the three, a newer one begins them; an arrow says which.
  show(year, to = this.windowFor(year)) {
    this.closeMonth()

    const view = this.viewTarget
    if (this.hasStripTarget && (to !== Number(view.dataset.to) || !this.inView(year))) this.from = this.follow(to)
    view.dataset.year = year
    view.dataset.to = to
    this.peeked = null
    this.paint()
  }

  windowFor(year) {
    const to = Number(this.viewTarget.dataset.to)
    if (!this.hasStripTarget) return to

    const { first, last } = this.row
    if (year < to - 2) return Math.max(year, first + 2)
    if (year > to) return Math.min(last, year + 2)
    return to
  }

  // Under a mouse a ring lights its year. A finger has the click, and while a
  // month is open the snail is about that month.
  peek(event) {
    if (event.pointerType !== "mouse" || this.viewTarget.dataset.month) return

    this.peeked = event.target.dataset.year || null
    this.paint()
  }

  unpeek() {
    if (!this.peeked) return

    this.peeked = null
    this.paint()
  }

  // ---------------------------------------------------------------- the row

  // Five years of all there are are in view. `from` is the first of them, and
  // the row is remembered across a change of tab and a return to the page.
  get row() {
    const { first, last, cells } = this.stripTarget.dataset
    return { first: Number(first), last: Number(last), cells: Number(cells) }
  }

  // Never past either end.
  within(from) {
    const { first, last, cells } = this.row
    return Math.max(first, Math.min(last - cells + 1, from))
  }

  // In view with the snail's three years: one older than them, the rest newer.
  follow(to) { return this.within(to - 3) }

  inView(year) { return year >= this.from && year < this.from + this.row.cells }

  // Put where it belongs without gliding there, and only then let it glide.
  layStrip() {
    if (!this.hasStripTarget) return

    this.from = Number(this.viewTarget.dataset.from) || this.from
    this.placeStrip()
    this.stripTarget.getBoundingClientRect()
    this.stripTarget.classList.add("is-live")
  }

  placeStrip() {
    if (!this.hasStripTarget) return

    const view = this.viewTarget
    const { first, last, cells } = this.row
    const year = Number(view.dataset.year)
    const to = Number(view.dataset.to)

    this.from = this.from ? this.within(this.from) : this.follow(to)
    view.dataset.from = this.from

    this.runTarget.style.setProperty("--shift", this.from - first)
    this.runTarget.style.setProperty("--held", to - 2 - first)
    this.runTarget.style.setProperty("--on", year - first)
    this.stripViewTarget.classList.toggle("is-fade-left", this.from > first)
    this.stripViewTarget.classList.toggle("is-fade-right", this.from + cells - 1 < last)
    this.arrowTargets.forEach((arrow) => { arrow.hidden = arrow.dataset.window !== view.dataset.to })

    // A year out of view is not a tab stop; the arrows reach it.
    this.yearLinkTargets.forEach((link) => {
      const seen = this.inView(Number(link.dataset.year))
      link.tabIndex = seen ? 0 : -1
      if (seen) link.removeAttribute("aria-hidden")
      else link.setAttribute("aria-hidden", "true")
    })
  }

  // A finger or the mouse drags the row, and it settles on whole years. It only
  // looks: what is chosen stays chosen.
  drag(event) {
    if (event.button !== 0) return

    this.letGo?.()
    const strip = this.stripTarget
    const { first, last, cells } = this.row
    const cell = this.stripViewTarget.getBoundingClientRect().width / cells
    const from = this.from
    let by = 0
    let dragged = false

    const move = (moved) => {
      const far = moved.clientX - event.clientX
      if (moved.pointerId !== event.pointerId || (!dragged && Math.abs(far) < 6)) return

      dragged = true
      // It gives a little past either end.
      by = Math.max(-(last - cells + 1 - from) * cell - 16, Math.min((from - first) * cell + 16, far))
      strip.classList.add("is-dragged")
      this.runTarget.style.setProperty("--drag", `${Math.round(by)}px`)
    }

    const release = (released) => {
      if (released.pointerId !== event.pointerId) return

      this.letGo()
      if (!dragged) return

      // The release's own click comes before anything queued now, and only it
      // is to be ignored.
      this.dragged = true
      setTimeout(() => { this.dragged = false })
      strip.classList.add("is-settling")
      strip.classList.remove("is-dragged")
      this.runTarget.style.removeProperty("--drag")
      this.from = this.within(from - Math.round(by / cell))
      this.placeStrip()
      this.settled = setTimeout(() => strip.classList.remove("is-settling"), 280)
    }

    this.letGo = () => {
      removeEventListener("pointermove", move)
      removeEventListener("pointerup", release)
      removeEventListener("pointercancel", release)
      this.letGo = null
    }
    addEventListener("pointermove", move)
    addEventListener("pointerup", release)
    addEventListener("pointercancel", release)
  }

  // ---------------------------------------------------------------- a month

  openMonth(event) {
    if (this.elsewhere(event)) return

    this.wanted = event.currentTarget.dataset.month
    // The frame holds these days already: Turbo would not ask again, so
    // nothing would ever arrive.
    if (this.hasDaysTarget && this.daysTarget.dataset.month === this.wanted) {
      event.preventDefault()
      this.enterMonth()
    }
  }

  monthLoaded() {
    if (!this.hasDaysTarget || this.daysTarget.dataset.month !== this.wanted) return

    this.mended()
    this.enterMonth()
  }

  enterMonth() {
    const view = this.viewTarget
    view.dataset.month = this.wanted
    view.dataset.year = this.wanted.slice(0, 4)
    this.wanted = this.peeked = this.day = null
    if (!this.monthDialogTarget.open) this.monthDialogTarget.show()
    this.paint()
    this.daysTarget.querySelector("[data-back]")?.focus({ preventScroll: true })
  }

  back(event) {
    const month = this.viewTarget.dataset.month
    if (!month || this.elsewhere(event)) return

    event.preventDefault()
    this.closeMonth()
    this.paint()
    this.viewTarget.querySelector(`a[data-month="${month}"]`)?.focus({ preventScroll: true })
  }

  closeMonth() {
    delete this.viewTarget.dataset.month
    this.wanted = this.day = null
    if (this.hasMonthDialogTarget && this.monthDialogTarget.open) this.monthDialogTarget.close()
  }

  peekDay(event) {
    this.day = event.currentTarget
    this.paint()
  }

  unpeekDay() {
    this.day = null
    this.paint()
  }

  // ---------------------------------------------------------------- drawing it

  paint() {
    if (!this.hasViewTarget || !this.yearTargets.length) return

    const { year, month, all, to } = this.viewTarget.dataset
    const chosen = this.yearTargets.find((section) => section.dataset.year === year)
    const lit = this.peeked || year

    this.yearTargets.forEach((section) => { section.hidden = Boolean(month) || section !== chosen })
    this.snailTargets.forEach((snail) => snail.toggleAttribute("hidden", snail.dataset.to !== to))
    this.pieceTargets.forEach((piece) => {
      const picked = month === `${piece.dataset.year}-${piece.dataset.month.padStart(2, "0")}`
      piece.classList.toggle("is-picked", picked)
      piece.classList.toggle("is-lit", month ? picked : Boolean(all) || piece.dataset.year === lit)
    })
    this.pillTargets.forEach((pill) => {
      this.mark(pill, pill.dataset.year === year)
      // Its name steps aside when it would cover the open month.
      const by = month?.startsWith(pill.dataset.year) && JSON.parse(pill.dataset.aside)[Number(month.slice(5))]
      if (by) pill.setAttribute("transform", `translate(${by[0]} ${by[1]})`)
      else pill.removeAttribute("transform")
    })
    this.yearLinkTargets.forEach((link) => {
      this.mark(link, link.dataset.year === year)
      link.classList.toggle("is-held", link.dataset.year >= to - 2 && link.dataset.year <= Number(to))
    })
    this.placeStrip()
    this.tabTargets.forEach((tab) => this.carry(tab, year, month, to))
    this.centre(month ? this.daysTarget : this.yearTargets.find((section) => section.dataset.year === lit))
  }

  mark(link, on) {
    link.classList.toggle("is-chosen", on)
    if (on) link.setAttribute("aria-current", "true")
    else link.removeAttribute("aria-current")
  }

  // A tab keeps the year, the snail's three years and the open month.
  carry(tab, year, month, to) {
    const url = new URL(tab.href)
    url.searchParams.set("year", year)
    if (this.hasStripTarget) url.searchParams.set("to", to)
    if (month) url.searchParams.set("month", month)
    else url.searchParams.delete("month")
    tab.href = url.pathname + url.search
  }

  // The number in the middle of the snail: of the day under the pointer, or
  // else of the open month, or of the year.
  centre(of) {
    const said = this.day || of
    this.snailTargets.forEach((snail) => {
      snail.querySelector(".tm-snail__big").textContent = said.dataset.big
      snail.querySelector(".tm-snail__small").textContent = said.dataset.small
      snail.querySelector("[role=img]").setAttribute("aria-label", of.dataset.picture)
    })
  }

  // ---------------------------------------------------------------- tabs

  // The pressed tab is replaced by the answer, and focus would be lost with it.
  keepTab(event) {
    if (document.activeElement === event.currentTarget) this.refocus = event.currentTarget.dataset.metric
  }

  // ---------------------------------------------------------- drawing itself

  // Under three years the snail draws itself, once, when half of it is in view.
  // The mask that holds it back is only pointed at from here, so a browser that
  // never gets this far shows the whole snail.
  armDrawing() {
    this.observer?.disconnect()
    const svg = this.snailTargets.find((snail) => snail.querySelector("mask"))
    const frame = this.frameTarget
    if (!svg || frame.dataset.drawn || reducedMotion()) return

    svg.querySelector(".tm-snail__ink").setAttribute("mask", "url(#tm-reveal)")
    this.observer = new IntersectionObserver(([ entry ]) => {
      if (entry.intersectionRatio < 0.5) return

      this.observer.disconnect()
      frame.dataset.drawn = "true"
      svg.classList.add("is-drawing")
      this.drawn = setTimeout(() => this.finishDrawing(), 1700)
    }, { threshold: 0.5 })
    this.observer.observe(svg)
  }

  finishDrawing() {
    clearTimeout(this.drawn)
    this.element.querySelectorAll(".tm-snail__ink[mask]").forEach((ink) => ink.removeAttribute("mask"))
  }

  // ---------------------------------------------------------- when it fails

  failed(event) {
    const frame = event.target.closest("turbo-frame")
    if (!frame) return

    event.preventDefault()
    this.broken = frame
    this.failedTarget.hidden = false
    this.element.classList.add("is-failed")
  }

  retry(event) {
    event.preventDefault()
    this.mended()
    this.broken.reload()
  }

  mended() {
    this.failedTarget.hidden = true
    this.element.classList.remove("is-failed")
  }

  // A click asking for a new tab or window is the browser's to answer.
  elsewhere(event) {
    return event.type === "click" && (event.metaKey || event.ctrlKey || event.shiftKey || event.button !== 0)
  }
}
