import { Controller } from "@hotwired/stimulus"
import { reducedMotion } from "controllers/fold"

// The app's one-column layout, and a screen too short to hold a header: the
// same two queries app.css asks.
const PHONE = "(max-width:859px), (max-height:560px) and (max-width:1023px)"
const SHORT = "(max-height:560px) and (max-width:1023px)"
// A phone's header: how tall it is big, and how much of it scrolling takes.
const HEAD = 388
const CUT = 204
// How long a phone's sheet takes to slide away, as app.css has it.
const SINK = 240

// Time machine, the last section of Patterns (SPEC §8.4.8). The server has
// drawn every year of the open tab, so choosing a year, or peeking at one, is
// moving classes and reading data attributes. A tab and a month's days are
// frames of their own.
//
// What is showing is written on the view itself (`data-year`, `data-month`), so
// a page restored from Turbo's cache comes back as it was left, and a view the
// server drew with a month open is already right.
//
// One markup, two layouts. A computer moves the snail's three years along its
// year row and opens a month in place. A phone lists every year's months under
// a header that shrinks, lights the year the header is over, and opens a month
// as a sheet. There all of it is a screen of its own, opened from a box on the
// page: `data-up` on the section says that it is, and `data-at` how far down it
// was when the page was set aside.
export default class extends Controller {
  static targets = [ "screen", "view", "frame", "failed", "snail", "piece", "pill", "year", "yearLink", "arrow", "tab",
                     "strip", "stripView", "run", "monthDialog", "days", "openDay", "told",
                     "picture", "head", "space", "listYear", "cell", "years", "yearsRun" ]

  // Before the targets connect, which can be before `connect` on a page
  // restored with its view already in it.
  initialize() {
    this.phoneScreen = matchMedia(PHONE)
    this.shortScreen = matchMedia(SHORT)
  }

  connect() {
    this.beforeCache = () => this.putAway()
    this.relay = () => this.relayout()
    this.scrolling = () => { this.tick ||= requestAnimationFrame(() => this.scrolled()) }

    document.addEventListener("turbo:before-cache", this.beforeCache)
    this.phoneScreen.addEventListener("change", this.relay)
    this.screenTarget.addEventListener("scroll", this.scrolling, { passive: true })
    addEventListener("resize", this.scrolling, { passive: true })

    this.comeBack()
    // Fetched once the page has settled, not when it is looked at, so that it
    // is there by the time somebody gets to it.
    this.soon = setTimeout(() => this.fetchNow(), 300)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.beforeCache)
    this.phoneScreen.removeEventListener("change", this.relay)
    this.screenTarget.removeEventListener("scroll", this.scrolling)
    removeEventListener("resize", this.scrolling)
    cancelAnimationFrame(this.tick)
    this.tick = null
    this.observer?.disconnect()
    this.letGo?.()
    clearTimeout(this.drawn)
    clearTimeout(this.settled)
    clearTimeout(this.soon)
    clearTimeout(this.sinking)
  }

  // Not while something is there or on its way: Turbo would ask twice, and the
  // second answer would take the pressed tab's focus with it.
  fetchNow() {
    if (this.hasViewTarget || this.frameTarget.hasAttribute("busy")) return

    this.frameTarget.loading = "eager"
  }

  // ---------------------------------------------------------------- a phone's screen

  open() {
    this.element.dataset.up = "true"
    this.fetchNow()
    this.screenTarget.classList.add("is-rising")
    this.comeBack()
  }

  risen(event) {
    if (event.target === this.screenTarget) this.screenTarget.classList.remove("is-rising")
  }

  // A tap on what is left of the page above it. The sheet's own margins are the
  // same element, so where the tap was decides.
  above(event) {
    if (event.target === this.screenTarget && event.clientY < this.screenTarget.getBoundingClientRect().top) this.shut(event)
  }

  shut(event) {
    event?.preventDefault()
    // Put away from here on, whatever happens while it slides.
    delete this.element.dataset.up
    this.sink(this.screenTarget)
  }

  // A sheet slides away and is closed when it is down. Anything else, and
  // anybody who asked for less motion, has it closed at once.
  sink(dialog, after = () => {}) {
    if (dialog.classList.contains("is-sinking")) return

    const close = () => {
      dialog.classList.remove("is-sinking", "is-rising")
      if (dialog.open) dialog.close()
      after()
    }
    if (!dialog.matches(":modal") || reducedMotion()) return close()

    dialog.classList.add("is-sinking")
    this.sinking = setTimeout(close, SINK)
  }

  // By the ✕, Escape or a phone's back gesture. A page being set aside closes
  // it too, and that one is to be found open again.
  screenClosed() {
    if (this.leaving || this.screenTarget.open) return

    delete this.element.dataset.up
    delete this.element.dataset.at
  }

  // Opened, or still open on a page that is back. Turbo's preview of a page it
  // is still fetching stays as it is: the page itself is on its way.
  comeBack() {
    const screen = this.screenTarget
    if (!this.phone || !this.element.dataset.up || screen.open) return
    if (document.documentElement.hasAttribute("data-turbo-preview")) return

    this.leaving = false
    screen.showModal()
    screen.scrollTop = Number(this.element.dataset.at) || 0
    delete this.element.dataset.at
    if (this.hasViewTarget) this.settle()
  }

  // Nothing to measure while a phone's screen is closed.
  get away() { return this.phone && !this.screenTarget.open }

  get phone() { return this.phoneScreen.matches }

  // A view arrives with the first load and with every change of tab.
  viewTargetConnected(view) {
    // Back from a day, the server draws the month open. Each view is marked, so
    // one the browser puts back keeps the place it was left at.
    const arriving = view.dataset.month && !view.dataset.settled
    view.dataset.settled = "true"
    this.peeked = this.day = this.wanted = null
    this.mended()
    this.comeBack()
    this.settle()
    if (arriving && this.phone && !this.away) this.standAt(view.dataset.month)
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
  // On a phone the three are fixed, and the page goes to the year's months.
  show(year, asked) {
    this.closeMonth()

    const view = this.viewTarget
    const to = this.phone ? this.groupOf(year) : asked || this.windowFor(year)
    if (this.hasStripTarget && (to !== Number(view.dataset.to) || !this.inView(year))) this.from = this.follow(to)
    view.dataset.year = year
    view.dataset.to = to
    this.peeked = null
    this.paint()
    if (this.phone) this.jump(year)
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
    this.yearLinkTargets.forEach((link) => this.reach(link, this.inView(Number(link.dataset.year))))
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

  // ---------------------------------------------------------------- the phone

  groupOf(year) {
    return Number(this.listYearTargets.find((section) => section.dataset.year === String(year)).dataset.group)
  }

  // Where the header stops: under the sheet's title and tabs. On its side only
  // the title stays.
  get stick() {
    const above = this.shortScreen.matches ? this.screenTarget.querySelector(".tm-top").offsetHeight
                                           : parseFloat(getComputedStyle(this.pictureTarget).top) || 0
    return this.screenTarget.getBoundingClientRect().top + above
  }

  // How far the months have gone up past there.
  get moved() {
    if (this.shortScreen.matches) return 0

    return Math.max(0, this.stick - this.spaceTarget.getBoundingClientRect().top)
  }

  // What the big header covers of what is below it. A phone on its side keeps
  // no header.
  get headroom() { return this.shortScreen.matches ? 0 : HEAD }

  // Choosing a year goes straight to its months, with the header big again. The
  // newest year's months are right under it already.
  jump(year) {
    const section = this.listYearTargets.find((one) => Number(one.dataset.year) === year)
    const newest = section === this.listYearTargets[0] && !this.shortScreen.matches
    const to = newest ? this.spaceTarget : section.querySelector(".tm-list__title")
    const by = to.getBoundingClientRect().top - this.stick - (newest ? 0 : this.headroom)

    // Above the newest months already, there is nothing to move.
    if (!(newest && by > 0)) this.screenTarget.scrollBy({ top: by, behavior: "instant" })
    this.anchor = this.moved
    this.shrink(0)
  }

  // A phone coming back from a day stands at the month's own row, so putting
  // the sheet away leaves it in front of them.
  standAt(month) {
    const row = this.viewTarget.querySelector(`.tm-list a[data-month="${month}"]`)
    if (!row) return

    this.screenTarget.scrollBy({ top: row.getBoundingClientRect().top - this.stick - this.headroom, behavior: "instant" })
    this.anchor = this.moved
    this.shrink(0)
    // Before this move, the year on top of the list was the one lit.
    this.viewTarget.dataset.year = month.slice(0, 4)
    this.viewTarget.dataset.to = this.groupOf(month.slice(0, 4))
    this.paint()
  }

  // The header's size follows the scroll, and the year lit in the snail is the
  // year of the first row under it. After a jump the header is big where it
  // landed, and shrinks as the page moves away either way.
  scrolled() {
    this.tick = null
    if (!this.hasViewTarget || !this.hasSpaceTarget || !this.yearTargets.length || this.away) return
    if (!this.phone) return this.shrink(0)

    const moved = this.moved
    if (this.anchor != null && Math.abs(moved - this.anchor) >= CUT) this.anchor = null
    const from = this.anchor == null ? moved : Math.min(Math.abs(moved - this.anchor), moved)
    const small = Math.min(1, from / CUT)

    this.shrink(small)

    // Where the page could not reach the year asked for, it stays lit anyway.
    if (this.shortScreen.matches || (this.anchor != null && Math.abs(moved - this.anchor) < 4)) return
    this.light(this.stick + HEAD - CUT * small)
  }

  shrink(small) {
    this.headTarget.style.setProperty("--p", small.toFixed(3))
    this.headTarget.classList.toggle("is-small", small > 0.58)
    this.headTarget.classList.toggle("is-tight", small > 0.95)

    this.snailTargets.forEach((snail) => {
      const tight = snail.dataset.tight.split(" ")
      const box = snail.dataset.full.split(" ").map((big, i) => (Number(big) + (tight[i] - big) * small).toFixed(1))
      snail.setAttribute("viewBox", box.join(" "))
    })
  }

  light(under) {
    const row = [ ...this.element.querySelectorAll(".tm-row") ].find((one) => {
      const box = one.getBoundingClientRect()
      return box.top + box.height / 2 > under
    })
    const year = row?.closest("[data-year]").dataset.year
    if (!year || year === this.viewTarget.dataset.year) return

    this.viewTarget.dataset.year = year
    this.viewTarget.dataset.to = this.groupOf(year)
    this.paint()
  }

  // A phone's strip: the snail's three years, moving in their fixed threes.
  placeYears() {
    if (!this.hasYearsTarget) return

    const to = Number(this.viewTarget.dataset.to)
    this.yearsRunTarget.style.setProperty("--shift", to - 2 - Number(this.yearsTarget.dataset.first))
    this.cellTargets.forEach((cell) => this.reach(cell, cell.dataset.year > to - 3 && cell.dataset.year <= to))
  }

  // A year out of view is not a tab stop; the arrows reach it.
  reach(link, seen) {
    link.tabIndex = seen ? 0 : -1
    if (seen) link.removeAttribute("aria-hidden")
    else link.setAttribute("aria-hidden", "true")
  }

  // ---------------------------------------------------------------- the screen

  // Everything a view needs to be right for the screen it is on.
  settle() {
    if (!this.yearTargets.length) return

    if (this.phone) this.viewTarget.dataset.to = this.groupOf(this.viewTarget.dataset.year)
    this.layStrip()
    this.raise()
    this.paint()
    this.scrolled()
    if (this.hasYearsTarget) {
      this.yearsTarget.getBoundingClientRect()
      this.yearsTarget.classList.add("is-live")
    }
  }

  // Turned, folded or resized across the two layouts.
  relayout() {
    // A computer has it in the page; an open month is worth a phone's screen.
    if (!this.phone && this.screenTarget.open) this.lower()
    if (this.phone && this.hasViewTarget && this.viewTarget.dataset.month) this.element.dataset.up = "true"
    this.comeBack()

    if (!this.hasViewTarget || !this.yearTargets.length) return

    const view = this.viewTarget
    this.anchor = null
    view.dataset.to = this.phone ? this.groupOf(view.dataset.year) : this.windowFor(Number(view.dataset.year))
    this.raise()
    this.paint()
    this.scrolled()
  }

  // An open month is a sheet on a phone and in its place on a computer.
  raise() {
    const dialog = this.monthDialogTarget
    if (this.away || !this.viewTarget.dataset.month || (dialog.open && dialog.matches(":modal") === this.phone)) return

    if (dialog.open) dialog.close()
    if (this.phone) dialog.showModal()
    else dialog.show()
  }

  // The page is about to be set aside. A sheet taken out of the document rather
  // than closed stays on top of the next page, so it is closed and left marked
  // as open, to be raised again on the way back. So is the screen under it.
  putAway() {
    this.finishDrawing()
    clearTimeout(this.sinking)
    this.element.querySelectorAll(".is-sinking").forEach((dialog) => dialog.classList.remove("is-sinking"))
    if (this.hasMonthDialogTarget && this.monthDialogTarget.matches(":modal")) {
      this.monthDialogTarget.close()
      if (this.viewTarget.dataset.month) this.monthDialogTarget.setAttribute("open", "")
    }
    if (!this.screenTarget.open) return

    this.element.dataset.at = Math.round(this.screenTarget.scrollTop)
    this.lower()
  }

  // Taken down, not put away by the person: it is to come up again.
  lower() {
    this.leaving = true
    this.screenTarget.classList.remove("is-rising")
    this.screenTarget.close()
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
    // Under a phone's sheet the page has not moved, so the year stays.
    if (!this.phone) view.dataset.year = this.wanted.slice(0, 4)
    this.wanted = this.peeked = this.day = null
    this.unpick()
    this.raise()
    this.paint()
    this.daysTarget.querySelector(this.phone ? ".tm-month-days__close" : "[data-back]")?.focus({ preventScroll: true })
  }

  // On a phone the first tap picks a day, and the button under the month opens it.
  pickDay(event) {
    if (!this.phone || this.elsewhere(event)) return

    event.preventDefault()
    const day = event.currentTarget
    this.unpick()
    day.classList.add("is-picked")
    this.openDayTarget.href = day.href
    this.openDayTarget.removeAttribute("aria-disabled")
    this.openDayTarget.textContent = day.dataset.say
    this.toldTarget.textContent = day.dataset.told
  }

  unpick() {
    this.element.querySelectorAll(".tm-day.is-picked").forEach((day) => day.classList.remove("is-picked"))
    if (!this.hasOpenDayTarget) return

    this.openDayTarget.removeAttribute("href")
    this.openDayTarget.setAttribute("aria-disabled", "true")
    this.openDayTarget.textContent = this.openDayTarget.dataset.none
    this.toldTarget.textContent = this.toldTarget.dataset.month
  }

  // A tap on the dimmed page above the sheet puts it away.
  backdrop(event) {
    if (this.phone && event.target === this.monthDialogTarget) this.back(event)
  }

  // Closed by the browser's own way, such as a phone's back gesture.
  sheetClosed() {
    if (!this.phone || !this.hasViewTarget || !this.viewTarget.dataset.month || this.monthDialogTarget.open) return

    this.closeMonth()
    this.paint()
  }

  back(event) {
    const month = this.viewTarget.dataset.month
    if (!month || this.elsewhere(event)) return

    event.preventDefault()
    this.closeMonth(() => {
      this.paint()
      // There is a card and a row for each month; the one on screen takes focus.
      const links = [ ...this.viewTarget.querySelectorAll(`a[data-month="${month}"]`) ]
      links.find((link) => link.offsetParent)?.focus({ preventScroll: true })
    })
  }

  closeMonth(after) {
    delete this.viewTarget.dataset.month
    this.wanted = this.day = null
    if (this.hasMonthDialogTarget && this.monthDialogTarget.open) this.sink(this.monthDialogTarget, after)
  }

  peekDay(event) {
    if (this.phone) return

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

    const { year, all, to } = this.viewTarget.dataset
    // On a phone an open month is a sheet over the page: the snail stays on its year.
    const month = this.phone ? undefined : this.viewTarget.dataset.month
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
    this.cellTargets.forEach((cell) => this.mark(cell, cell.dataset.year === year))
    this.arrowTargets.forEach((arrow) => { arrow.hidden = arrow.dataset.window !== to })
    this.placeStrip()
    this.placeYears()
    this.tabTargets.forEach((tab) => this.carry(tab, year, this.viewTarget.dataset.month, to))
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
    this.headTarget.querySelector(".tm-head__when").textContent = said.dataset.small
    this.headTarget.querySelector(".tm-head__big").textContent = said.dataset.big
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
