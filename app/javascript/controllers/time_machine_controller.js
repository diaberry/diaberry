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
                     "strip", "monthDialog", "days" ]

  connect() {
    this.beforeCache = () => this.finishDrawing()
    document.addEventListener("turbo:before-cache", this.beforeCache)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    this.observer?.disconnect()
    clearTimeout(this.drawn)
  }

  // A view arrives with the first load and with every change of tab.
  viewTargetConnected() {
    this.peeked = this.day = this.wanted = null
    this.mended()
    this.centreStrip("instant")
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
    this.show(event.currentTarget.dataset.year)
  }

  ring(event) {
    const year = event.target.dataset.year
    if (year) this.show(year)
  }

  show(year) {
    this.closeMonth()
    this.viewTarget.dataset.year = year
    this.peeked = null
    this.paint()
    this.centreStrip(reducedMotion() ? "instant" : "smooth")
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

    const { year, month, all } = this.viewTarget.dataset
    const chosen = this.yearTargets.find((section) => section.dataset.year === year)
    const group = chosen.dataset.group
    const lit = this.peeked || year

    this.yearTargets.forEach((section) => { section.hidden = Boolean(month) || section !== chosen })
    this.snailTargets.forEach((snail) => snail.toggleAttribute("hidden", snail.dataset.group !== group))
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
      link.classList.toggle("is-held", link.dataset.group === group)
    })
    this.arrowTargets.forEach((arrow) => { arrow.hidden = arrow.dataset.group !== group })
    this.tabTargets.forEach((tab) => this.carry(tab, year, month))
    this.centre(month ? this.daysTarget : this.yearTargets.find((section) => section.dataset.year === lit))
  }

  mark(link, on) {
    link.classList.toggle("is-chosen", on)
    if (on) link.setAttribute("aria-current", "true")
    else link.removeAttribute("aria-current")
  }

  // A tab keeps the year and the open month.
  carry(tab, year, month) {
    const url = new URL(tab.href)
    url.searchParams.set("year", year)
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

  // The three years the snail shows, in the middle of the run.
  centreStrip(behavior) {
    if (!this.hasStripTarget) return

    const run = this.stripTarget
    const held = run.querySelectorAll(".is-held")
    if (!held.length) return

    const box = run.getBoundingClientRect()
    const middle = (held[0].getBoundingClientRect().left + held[held.length - 1].getBoundingClientRect().right) / 2
    run.scrollTo({ left: run.scrollLeft + middle - (box.left + box.width / 2), behavior })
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
