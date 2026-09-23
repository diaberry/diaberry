import { Controller } from "@hotwired/stimulus"
import { fold, unfold, reducedMotion } from "controllers/fold"

// The change sheet's two gates, and the schedule editor's circular day
// (SPEC §8.11.3).
//
// It reads data attributes and the form's own fields, and submits the form.
// Nothing here fetches anything, and nothing here knows what a setting means:
//
// - **valid** is the browser's own answer. Every number field carries the row's
//   `step`, `min` and `max`, so `checkValidity()` is the whole test and the
//   native input does the rounding.
// - **dirty** is a comparison of the form against the snapshot taken when it
//   opened. No type knowledge at all: a value put back the way it was is not
//   dirty, and an enum whose current option is not among the chips is dirty the
//   moment anything is picked.
//
// Save is enabled only on both. `Because…`, the date line and the same-day
// warning are hidden until dirty — you cannot write a reason for a change you
// have not made.
const MINUTES_IN_DAY = 24 * 60
// The picker's step, `Clock::GRID` on the server (SPEC §8.11.3).
const GRID = 30
// If the swap the close was started for never arrives, put the sheet back
// rather than leave a page with a hole where a setting was. The same number
// `accordion` gives a section for the same reason.
const GIVE_UP_MS = 1500
const LEAVING = "is-leaving"

export default class extends Controller {
  static targets = [
    "form", "save", "saveIdle", "whenDirty", "number", "other", "flag",
    "schedule", "step", "from", "to", "template", "cancel",
    "saveWarn", "warning", "warningText", "calendar", "onDate", "dateToday",
    "dateChosen", "dateLabel",
    "plain", "plainIdle", "saveLabel", "saveWarnLabel", "bounds"
  ]
  static values = {
    dec: { type: Number, default: 0 },
    step: { type: Number, default: 1 },
    min: Number,
    max: Number,
    today: String,
    // One line per day that already carries a change, rendered by the server
    // so the copy and the setting names never come from here.
    notices: { type: Object, default: {} },
    // The days that already carry a running Therapy experiment: saving onto
    // one of those adds to it rather than starting a second (SPEC §8.11.3).
    bundles: { type: Object, default: {} },
    monitorLabel: String,
    bundleLabel: String,
    monitorAnyway: String
  }

  connect() {
    this.baseline = this.snapshot()
    this.syncBoundaries()
    this.refresh()
    this.focusFirst()

    this.frame = this.element.closest("turbo-frame")
    this.holdTheSwap = (event) => this.hold(event)
    this.frame?.addEventListener("turbo:before-frame-render", this.holdTheSwap)
  }

  disconnect() {
    this.frame?.removeEventListener("turbo:before-frame-render", this.holdTheSwap)
    this.settled()
  }

  // ---- shutting the sheet (SPEC §8.11.3) ---------------------------------

  // Save and Cancel both take the sheet away, and both used to take it away in
  // one frame: the row below it jumped up by a whole sheet's height the instant
  // the swap landed (user report: "it just bam pushes it back"). So the press starts
  // the close and the swap waits for it — the same two halves a section is
  // already shut in (§8.11.2), and the reason `accordion` does its half at the
  // press rather than at the swap: the thing that has to go is still there.
  //
  // It shuts to **the height of a row**, not to nothing. A row is what arrives
  // in its place, so folding to nothing would slide everything below up and
  // then drop it back by those 44px — one motion made into two, which is the
  // jolt this is here to remove.
  shut() {
    const from = this.element.getBoundingClientRect().height
    if (!from || !this.element.animate || reducedMotion()) return

    this.settled()
    this.element.classList.add(LEAVING)
    this.closing = fold(this.element, from, this.rowHeight(), { fill: "forwards" })
    this.giveUp = setTimeout(() => this.settled(), GIVE_UP_MS)
  }

  // Turbo's own hook for taking the swap over, which `frame-swap` and
  // `accordion` use to measure around it. Here it is used to hold it: the frame
  // does not change until what is leaving has left.
  hold(event) {
    if (!this.closing) return

    const render = event.detail.render
    event.detail.render = async (currentFrame, newFrame) => {
      await this.closing.finished.catch(() => {})
      await render(currentFrame, newFrame)
    }
  }

  // The row that comes back, measured off the rows it sits among rather than
  // written down here: they are all the same height, and a setting whose name
  // wraps makes a taller one than any number in this file could know about.
  rowHeight() {
    const twin = this.element.closest(".th-sheet")?.querySelector(".th-row:not(.is-open) .th-row__tap")
    return twin ? twin.getBoundingClientRect().height : 0
  }

  // Where the close ends, and where one that was interrupted is put: nothing
  // clipping the sheet, nothing holding it half-shut, and no timer left to fire
  // at a sheet that has already gone.
  settled() {
    clearTimeout(this.giveUp)
    this.closing?.cancel()
    this.closing = null
    this.element.classList.remove(LEAVING)
    unfold(this.element)
  }

  // ---- the two gates -----------------------------------------------------

  refresh() {
    const dirty = this.snapshot() !== this.baseline
    const valid = this.formTarget.checkValidity()
    const ready = dirty && valid
    const notice = this.notice()

    // One pair shown at a time: inert until the value is really different,
    // green once it is, coral when the day already carries a change. The coral
    // one never blocks — it says "anyway" and saves. We recommend; the user
    // decides. Both buttons stay in the warn state, so the row never changes
    // shape under the person reading it.
    this.saveIdleTarget.hidden = ready
    this.saveTarget.hidden = !ready || !!notice
    if (this.hasSaveWarnTarget) this.saveWarnTarget.hidden = !ready || !notice
    if (this.hasPlainTarget) {
      this.plainTarget.hidden = !ready
      this.plainIdleTarget.hidden = ready
    }
    this.labelMonitor(this.bundling())

    // Why the button is grey, and only while it is grey for that reason. The
    // sentence is the server's — nothing here knows what a setting means, or
    // what unit it is in.
    if (this.hasBoundsTarget) this.boundsTarget.hidden = valid

    if (this.hasWarningTarget) {
      this.warningTarget.hidden = !(dirty && notice)
      if (notice) this.warningTextTarget.textContent = notice
    }
    this.whenDirtyTargets.forEach((element) => { element.hidden = !dirty })
  }

  // What the day being saved already carries, if anything.
  notice() {
    return this.noticesValue[this.chosenDate()] ?? null
  }

  // Whether that day already has a running experiment about it.
  bundling() {
    return this.bundlesValue[this.chosenDate()] === true
  }

  // Two settings changed on one day cannot be told apart, so the second one
  // joins the first rather than starting a rival. The button says so.
  labelMonitor(bundle) {
    if (this.hasSaveLabelTarget) {
      this.saveLabelTarget.textContent = bundle ? this.bundleLabelValue : this.monitorLabelValue
    }
    if (this.hasSaveWarnLabelTarget) {
      this.saveWarnLabelTarget.textContent = bundle ? this.bundleLabelValue : this.monitorAnywayValue
    }
  }

  chosenDate() {
    const chosen = this.hasOnDateTarget ? this.onDateTarget.value : ""
    return chosen || this.todayValue
  }

  // Everything the form would submit, in order. `FormData` skips a disabled or
  // unchecked field, which is exactly what "what would be saved" means.
  snapshot() {
    return [...new FormData(this.formTarget).entries()]
      .map(([name, value]) => `${name}=${value}`)
      .join("&")
  }

  focusFirst() {
    const first = this.formTarget.querySelector("input[type=number], input[type=text]")
    if (!first) return
    first.focus()
    if (first.type === "text") first.setSelectionRange(first.value.length, first.value.length)
  }

  // Escape puts the sheet back the way it was, which is what Cancel does — so
  // it goes through the same link rather than a second path to the same place.
  key(event) {
    if (event.key !== "Escape") return
    event.preventDefault()
    if (this.hasCancelTarget) this.cancelTarget.click()
  }

  // ---- the date (SPEC §8.11.3) -------------------------------------------

  // Today, stated as text rather than offered as a control — it is today
  // almost every time. This is where the answer becomes no.
  openCalendar(event) {
    event.preventDefault()
    this.calendarTarget.hidden = false
  }

  // A plain button rather than a link, so writing the date down does not
  // navigate away from the value and the reason the user has typed.
  pickDay(event) {
    event.preventDefault()
    const { date, label } = event.currentTarget.dataset

    this.onDateTarget.value = date === this.todayValue ? "" : date
    this.dateLabelTarget.textContent = label
    this.showDateLine()
    // Picking a day closes the calendar, which is the whole of the gesture.
    this.calendarTarget.hidden = true
    this.refresh()
  }

  pickToday(event) {
    event.preventDefault()
    this.onDateTarget.value = ""
    this.showDateLine()
    this.calendarTarget.hidden = true
    this.refresh()
  }

  showDateLine() {
    const backdated = this.onDateTarget.value !== ""
    this.dateTodayTarget.hidden = backdated
    this.dateChosenTarget.hidden = !backdated
  }

  // ---- the stepper -------------------------------------------------------

  up(event) { this.nudge(event, 1) }
  down(event) { this.nudge(event, -1) }

  // `stepUp`/`stepDown` are the native ones: they respect the row's own step,
  // clamp at its bounds, and round to the places the step implies. An empty
  // field starts from the row's minimum rather than from nothing.
  nudge(event, direction) {
    const input = event.currentTarget.parentElement.querySelector("input[type=number]")
    if (!input) return

    if (input.value === "") {
      input.value = this.clamped(this.hasMinValue ? this.minValue : 0)
    } else {
      try {
        direction > 0 ? input.stepUp() : input.stepDown()
      } catch {
        input.value = this.clamped(parseFloat(input.value) + direction * this.stepValue)
      }
    }
    input.dispatchEvent(new Event("input", { bubbles: true }))
  }

  clamped(number) {
    let value = number
    if (this.hasMinValue) value = Math.max(this.minValue, value)
    if (this.hasMaxValue) value = Math.min(this.maxValue, value)
    return value.toFixed(this.decValue)
  }

  // ---- the schedule's circular day ---------------------------------------

  // Editing a segment's `to` moves the *next* segment's start, and the last
  // segment's `to` is the first segment's start — so the two rows that share a
  // boundary always agree and the day is covered with no gaps.
  boundary(event) {
    const steps = this.orderedSteps()
    const index = steps.indexOf(event.currentTarget.closest("[data-therapy-editor-target='step']"))
    if (index < 0) return

    const next = steps[(index + 1) % steps.length]
    next.querySelector("[data-therapy-editor-target='from']").value = event.currentTarget.value
    this.syncBoundaries()
    this.refresh()
  }

  // A start time moving is the same boundary from the other end.
  retime() {
    this.syncBoundaries()
    this.refresh()
  }

  // Every `to` is a read of the next `from`, so it is never stored and never
  // submitted — it is a second way of editing one boundary.
  syncBoundaries() {
    const steps = this.orderedSteps()
    steps.forEach((step, index) => {
      const next = steps[(index + 1) % steps.length]
      const to = step.querySelector("[data-therapy-editor-target='to']")
      const from = next.querySelector("[data-therapy-editor-target='from']")
      if (to && from) to.value = from.value
    })
    this.showDrops(steps.length)
  }

  orderedSteps() {
    if (!this.hasScheduleTarget) return []
    return [...this.scheduleTarget.querySelectorAll(":scope > [data-therapy-editor-target='step']")]
  }

  // Never the last one: a day has to be covered.
  showDrops(count) {
    this.orderedSteps().forEach((step) => {
      const drop = step.querySelector("[data-action*='dropStep']")
      if (drop) drop.hidden = count < 2
    })
  }

  addStep(event) {
    const clone = this.templateTarget.content.firstElementChild.cloneNode(true)
    this.nameFields(clone)
    event.currentTarget.before(clone)
    this.suggestTime(clone)
    this.syncBoundaries()
    this.refresh()
  }

  dropStep(event) {
    if (this.orderedSteps().length < 2) return
    event.currentTarget.closest("[data-therapy-editor-target='step']").remove()
    this.syncBoundaries()
    this.refresh()
  }

  // The template's fields carry no name, so an unused template submits
  // nothing. Naming them is what puts a step into the list.
  nameFields(step) {
    const names = ["steps[][t]", "steps[][v]", "steps[][high]"]
    const fields = [
      step.querySelector("[data-therapy-editor-target='from']"),
      ...step.querySelectorAll("[data-therapy-editor-target='number']")
    ]
    fields.forEach((field, index) => {
      if (field && names[index]) field.name = names[index]
    })
  }

  // Halfway between the last start and midnight, so a new step lands somewhere
  // plausible — on the picker's half-hour grid, because a value the list does
  // not offer cannot be set, and never on a start that exists, which the
  // server refuses as unreadable. After a last start of 23:30 there is nothing
  // later, so it looks earlier instead.
  suggestTime(step) {
    const from = step.querySelector("[data-therapy-editor-target='from']")
    if (!from || from.value) return

    const taken = new Set(this.orderedSteps()
      .map((each) => each.querySelector("[data-therapy-editor-target='from']").value)
      .filter((value) => value))
    const previous = [...taken].map((value) => this.minutes(value))
    const last = previous.length ? Math.max(...previous) : 0
    const halfway = last + (MINUTES_IN_DAY - last) / 2
    const start = Math.min(MINUTES_IN_DAY - GRID, Math.round(halfway / GRID) * GRID)

    const later = []
    for (let minute = start; minute < MINUTES_IN_DAY; minute += GRID) later.push(minute)
    const earlier = []
    for (let minute = start - GRID; minute >= 0; minute -= GRID) earlier.push(minute)

    const free = [...later, ...earlier].find((minute) => !taken.has(this.clock(minute)))
    if (free !== undefined) from.value = this.clock(free)
  }

  minutes(clock) {
    const [hours, mins] = clock.split(":").map(Number)
    return hours * 60 + mins
  }

  // The stored "HH:MM" a field holds, never what a person reads — the picker's
  // labels are the server's, in the reader's own clock (SPEC §4.9).
  clock(minute) {
    const hours = Math.floor(minute / 60)
    return `${String(hours).padStart(2, "0")}:${String(minute % 60).padStart(2, "0")}`
  }
}
