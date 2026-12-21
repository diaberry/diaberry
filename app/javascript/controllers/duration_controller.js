import { Controller } from "@hotwired/stimulus"

// A length of time as two boxes, hours and minutes (SPEC §8.11.3).
//
// The boxes send nothing. The one field the form submits is `total`: minutes,
// with the row's own `min`, `max` and `step`, so the browser's own validity
// check is still the whole test and the change sheet's two gates read the form
// as they always did. An empty box is zero, and both empty is no answer.
//
// This reads data attributes and the two boxes, and nothing here fetches
// anything or knows what the setting means.
export default class extends Controller {
  static targets = ["hours", "minutes", "total"]
  static values = {
    min: Number,
    max: Number,
    // The minutes box moves by this much: Trio's wheel goes by fives, Loop's
    // countdown by quarter hours.
    step: { type: Number, default: 1 }
  }

  // Every keystroke keeps the submitted total in step, and nothing is rewritten
  // under the cursor: `90` in the minutes box stays `90` until it is left.
  typed() {
    const total = this.read()
    this.totalTarget.value = total === null ? "" : this.shorten(total)
  }

  // Leaving a box. Minutes past an hour become an hour: `90` min is `1` hr and
  // `30` min. Only a length the row could hold is tidied; one that cannot is
  // left as typed, beside the hint that says why Save is grey.
  settle() {
    // A box emptied by a browser's own clear fires `change` and no `input`.
    this.typed()

    const total = this.read()
    if (total === null || !Number.isInteger(total)) return
    if (total < this.minValue || total > this.maxValue) return

    this.write(total)
  }

  hoursUp() { this.byHours(1) }
  hoursDown() { this.byHours(-1) }
  minutesUp() { this.byMinutes(1) }
  minutesDown() { this.byMinutes(-1) }

  // An empty field starts from the row's minimum, as the other steppers do.
  byHours(direction) {
    const current = this.read()
    this.write(current === null ? this.minValue : this.clamped(current + direction * 60))
  }

  // To the next multiple of the step, as the native stepper goes: from 7 by
  // fives, up is 10 and down is 5. Past 55 it carries into the hour, and below
  // zero it borrows one.
  byMinutes(direction) {
    const current = this.read()
    if (current === null) return this.write(this.minValue)

    const step = this.stepValue
    const grid = direction > 0
      ? Math.floor(current / step) * step + step
      : Math.ceil(current / step) * step - step
    this.write(this.clamped(grid))
  }

  // The length the two boxes say, in minutes; nothing while both are empty.
  read() {
    const hours = this.hoursTarget.value
    const minutes = this.minutesTarget.value
    if (hours === "" && minutes === "") return null

    return Number(hours || 0) * 60 + Number(minutes || 0)
  }

  write(total) {
    const hours = Math.floor(total / 60)
    const minutes = total % 60
    this.hoursTarget.value = hours === 0 ? "" : String(hours)
    this.minutesTarget.value = minutes === 0 ? "" : String(minutes)
    this.totalTarget.value = this.shorten(total)
    // The form listens for `input`, which is how Save finds out.
    this.totalTarget.dispatchEvent(new Event("input", { bubbles: true }))
  }

  clamped(total) {
    return Math.min(this.maxValue, Math.max(this.minValue, total))
  }

  // 0.1 + 0.2 is not 0.3, and a typed fraction is refused by its own box, so
  // the total need only not carry floating-point dust.
  shorten(total) {
    return String(Math.round(total * 1e6) / 1e6)
  }
}
