import { Controller } from "@hotwired/stimulus"

// Says so when a press did not get through (SPEC §8.8).
//
// A save that worked is silent: the chip lights, the toggle turns, and that is
// the whole answer. Which makes the one that did not work the dangerous case,
// because nothing happening would read as "it worked". Two ways it goes wrong,
// and the server gets no say in either:
//
// - The request never arrived: no connection, or the server is down. Turbo
//   writes it to the console and nothing else.
// - The server answered with something that is not one of our pages: a 500, or
//   a 502 from whatever sits in front of it. Turbo draws it, which swaps the
//   profile for an error page and puts the person back at the top of nothing.
//
// Either way a line goes under the control that was pressed, in the same small
// coral type as every other refusal on the page, and the page stays as it was.
// A refusal the app means (a 422, drawn by the page that comes back) is left
// alone, as is anything that worked.
//
// Under the second sentence, close to it, is a link to the issue form: that is
// the app answering with an error, which is a bug to report. The first is a
// connection that is not there, which is not Diaberry's to report. The link is
// drawn from two data attributes the page carries and never requested: it opens
// in a new tab, on a click, with `noopener noreferrer`, so this server's
// address goes with it to no one (SPEC §8.8 item 7).
//
// Forms only. A link or a frame reloading itself is not a press that was meant
// to save something, and "that was not saved" would be a false thing to say
// about it.
//
// The line is not part of the server's HTML, so the next morph removes it, and
// the next submit takes it back before it starts.
const LINE = "data-save-failure-line"

export default class extends Controller {
  static values = { unreachable: String, broken: String, reportUrl: String, reportLabel: String }

  clear() {
    this.element.querySelectorAll(`[${LINE}]`).forEach((line) => line.remove())
  }

  unreachable(event) {
    this.fail(event.target, this.unreachableValue)
  }

  answered(event) {
    const response = event.detail.fetchResponse
    if (!(event.target instanceof HTMLFormElement)) return
    if (!response.failed || response.statusCode === 422) return

    // Turbo's own next step is to draw whatever came back.
    event.preventDefault()
    this.fail(event.target, this.brokenValue, true)
  }

  fail(form, text, report = false) {
    if (!(form instanceof HTMLFormElement)) return

    this.clear()
    this.putBack(form)
    this.say(form, text, report)
  }

  // The hidden radio, the select and the chosen file have all moved by the time
  // the press is sent, and the page that would have redrawn them never comes.
  // Left where they are, picking the same one again changes nothing, so no
  // `change` fires and "try again" would do nothing at all. Text a person typed
  // stays: a date or a name is worth a second go without being written again.
  putBack(form) {
    form.querySelectorAll("input[type=radio], input[type=checkbox]").forEach((input) => {
      input.checked = input.defaultChecked
    })
    form.querySelectorAll("select option").forEach((option) => {
      option.selected = option.defaultSelected
    })
    form.querySelectorAll("input[type=file]").forEach((input) => { input.value = "" })
  }

  // At the foot of the section the press came from: every section on the page
  // is a `.stack`, and a column is where a line under the control belongs. A
  // form inside a dialog keeps it inside the dialog, which is where the person
  // is looking. The sentence and its link are one block, so the link sits a
  // line under the sentence and not a section's gap away from it, and the one
  // attribute that marks the block is what `clear` and the next morph remove.
  say(form, text, report) {
    const line = document.createElement("div")
    line.className = "stack stack-2"
    line.setAttribute(LINE, "")

    const sentence = document.createElement("span")
    sentence.className = "field-error"
    sentence.setAttribute("role", "alert")
    sentence.textContent = text
    line.append(sentence)

    if (report && this.hasReportUrlValue && this.reportUrlValue) line.append(this.reportLink())

    const room = form.closest("dialog") || this.element
    const section = form.closest(".stack")
    ;(section && room.contains(section) ? section : form.parentElement).append(line)
  }

  reportLink() {
    const link = document.createElement("a")
    link.className = "link-button save-failure__report"
    link.href = this.reportUrlValue
    link.textContent = this.reportLabelValue
    link.target = "_blank"
    link.rel = "noopener noreferrer"
    link.setAttribute("data-turbo", "false")
    return link
  }
}
