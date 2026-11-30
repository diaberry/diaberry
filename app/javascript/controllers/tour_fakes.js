// What the example does when something is pressed on a saved screen (SPEC §8.13).
//
// The real front end runs on the copy, so what a screen does by itself (a hover
// reads, a tray folds, a menu opens) needs nothing here. What it cannot do is
// write or go anywhere, and that is what this answers: a press on something the
// example knows how to do *looks* done, by moving or showing markup the copy
// already holds; a press on anything else is refused, with a line that says so.
//
// Installed on each document as it arrives, in the capture phase, so that it is
// asked before the page's own code is: the tag tray's own handler would send a
// request, and the page's policy would refuse it, so it must never be reached.
// The same doors serve the cursor and a person, so what the cursor shows is what
// a person who tries it gets.
export function install(stage, doc) {
  const dragging = { on: false, painted: new Set() }

  doc.addEventListener("click", (event) => pressed(stage, event), true)
  // A form is never sent. One that Enter submits is answered as its button is.
  doc.addEventListener("submit", (event) => {
    stop(event)
    const marked = event.submitter?.closest?.("[data-tour]")
    const press = namesOf(marked).map((name) => PRESSES[name]).find(Boolean)
    if (press) press(stage, marked)
    else stage.refused(event.target)
  }, true)

  doc.addEventListener("pointerdown", (event) => paintFirst(stage, event, dragging), true)
  doc.addEventListener("pointerover", (event) => paintMore(stage, event, dragging), true)
  const release = () => { dragging.on = false; dragging.painted.clear() }
  doc.addEventListener("pointerup", release, true)
  doc.addEventListener("pointercancel", release, true)
}

function stop(event) {
  event.preventDefault()
  event.stopImmediatePropagation()
}

// ---- links and buttons -------------------------------------------------------------------

// What a press on a marked thing does, by its `data-tour` name. A name not here
// does nothing of its own: a button that works without the server (the pen, a
// chip) is left to the page, and a link is refused.
const PRESSES = {
  // "Last 2 weeks" opens the period box. The real page opens it by asking the
  // server for the page with the box open; the box is already on the copy, shut.
  period: (stage) => {
    const box = periodBox(stage)
    if (box && !box.open) box.showModal()
  },

  // "1 month": the app answers with the box as it looks with a month chosen.
  month: (stage, chip) => {
    if (chip.getAttribute("aria-pressed") === "true") return

    const panel = stage.find("dialog")
    const chosen = stage.copy("period-month")
    if (panel && chosen) panel.replaceChildren(chosen)
    else stage.refused(chip)
  },

  // Save is the way to the month; a box saved without a month chosen has
  // nothing to change.
  save: (stage) => {
    const month = stage.find("month")
    if (month?.getAttribute("aria-pressed") === "true" && stage.name !== "diary_month") stage.go("diary_month")
    else periodBox(stage)?.close()
  },

  // The ✕ and Cancel, and Escape and a click beside the box, which use the ✕.
  close: (stage) => periodBox(stage)?.close(),

  // "Start experiment": the run begins, as the app answers it. The card shuts, the
  // run's row comes in after the others, and the line the app draws above the
  // card says it has started. Nothing is saved.
  "exp-save": (stage) => startRun(stage),

  // "Save without monitoring": the change is written down, as the app answers it,
  // with the new entry first on the timeline.
  record: (stage) => recordChange(stage),

  // The appointment desk: a question is written down, ticked off, and kept.
  "ask-add": (stage) => addQuestion(stage),
  "ask-check": (stage) => tickQuestion(stage),
  keep: (stage) => keepVisit(stage),

  // Reports: the report is made from what is on the builder. The example has one
  // report to show, made with the Diary switched on, so that is the only builder
  // it makes one from; any other would be answered with a report that says what
  // the builder did not.
  make: (stage, button) => (stage.name === "reports_diary" ? stage.go("report") : stage.refused(button)),

  // Save as PDF and Print are the browser's print dialog, which has no place in
  // a frame of saved screens.
  pdf: (stage, button) => stage.refused(button),
  print: (stage, button) => stage.refused(button),

  // Sharing: a person or a device is added, its link made, its panel closed, and
  // the panel set up from another device.
  "add-person": (stage) => compose(stage, "person"),
  "add-device": (stage) => compose(stage, "device"),
  "share-cancel": (stage) => cancelCompose(stage),
  "make-link": (stage, button) => makeLink(stage, button),
  "share-close": (stage) => closePanel(stage),
  "setup-open": (stage, button) => showSetup(stage, button)
}

// A change saved on Therapy. The app's answer is the page with the entry already
// on it, drawn with the step's own words for the reason; what was typed is what
// the entry says, and a change saved with nothing typed says what the app says of
// an entry with no reason (it asks for one), in the words an entry like that has
// on this very page.
async function recordChange(stage) {
  const why = stage.find("why")?.value.trim() ?? ""
  await stage.go("therapy_saved")

  const entry = stage.find("entry-first")
  const label = entry?.querySelector("[data-inline-edit-target=label]")
  const field = entry?.querySelector("input[name=reason]")
  if (!label || !field) return

  const ask = stage.document.querySelector(".th-entry__ask")
  if (why) {
    label.className = "th-entry__why"
    label.textContent = why
  } else if (ask) {
    label.className = ask.className
    label.textContent = ask.textContent
  }
  field.value = why
}

// ---- the appointment desk ----------------------------------------------------------------

const listOfQuestions = (stage) => stage.document.getElementById("questions")
const questionWritten = (stage) =>
  stage.document.querySelector("#questions .ask-row__text span")?.textContent.trim() ?? ""

// The app answers a change to the list with the whole list, so the example swaps
// in the copy it holds of that list (with the question on it, or ticked off) and
// fills in the words.
function swapList(stage, template, text) {
  const fresh = stage.copy(template, { TEXT: text })?.firstElementChild
  const old = listOfQuestions(stage)
  if (!fresh || !old) return stage.refused(old)

  old.replaceWith(fresh)
  fresh.querySelector("[data-tour~=ask-input]")?.focus()
}

// A question written down. An empty field adds nothing, as the app's does; the
// example's list holds the one question, so a second is not part of it.
function addQuestion(stage) {
  const field = stage.find("ask-input")
  const text = field?.value.trim() ?? ""
  if (!field) return stage.refused(null)
  if (!text) return field.focus()
  if (questionWritten(stage)) return stage.refused(field)

  swapList(stage, "questions-added", text)
}

// The tick on the question: asked, or back to still to ask.
function tickQuestion(stage) {
  const row = stage.document.querySelector("#questions .ask-row")
  if (!row) return stage.refused(null)

  swapList(stage, row.classList.contains("ask-row--done") ? "questions-added" : "questions-asked", questionWritten(stage))
}

// Keeping the visit. The app answers with the desk as it is after: the visit is
// "Last time", the list is empty. The copy of that desk was drawn with the step's
// words for the question and what was said; what was written here is what it says,
// line by line, as the app writes a note. A visit with nothing asked, or nothing
// said, is one the example has no picture of.
async function keepVisit(stage) {
  const said = stage.find("said-input")?.value.trim() ?? ""
  const asked = questionWritten(stage)
  if (!said || !asked) return stage.refused(stage.find("keep"))

  await stage.go("appointments_kept")

  const question = stage.find("kept-question")
  if (question) question.textContent = asked

  const [ first, ...rest ] = stage.all("kept-said")
  if (!first) return

  rest.forEach((paragraph) => paragraph.remove())
  const lines = said.split(/\n+/).map((line) => line.trim()).filter(Boolean)
  first.textContent = lines[0]
  let last = first
  for (const line of lines.slice(1)) {
    const next = first.cloneNode(false)
    next.textContent = line
    last.after(next)
    last = next
  }
}

// ---- sharing -----------------------------------------------------------------------------

// The two buttons that add, held while the form that takes their place is there,
// so that Cancel (and Make a link) can put them back.
const buttons = new WeakMap()

const shareSection = (stage) => stage.document.querySelector("#sharing .sharing")

// "Add a person" and "Add a device": the app answers with the section and the form
// where the buttons were.
function compose(stage, kind) {
  const adding = stage.document.querySelector(".sharing__add")
  const form = stage.copy(`share-composer-${kind}`)?.firstElementChild
  if (!adding || !form) return stage.refused(adding)

  buttons.set(stage.document, adding)
  adding.replaceWith(form)
  form.querySelector("[data-tour~=share-name]")?.focus()
}

function cancelCompose(stage) {
  const form = stage.document.querySelector(".share-composer")
  const adding = buttons.get(stage.document)
  if (form && adding) form.replaceWith(adding)
}

// "Make a link": the app answers with the new row in the list, the form gone and
// the panel that hands the link over open on top. The row and the panel are the
// copy's own, with the name written in; a person's avatar is drawn as the form's
// preview drew it, which is the app's own twenty lines for it. A photo is not
// made into a row, because the row would say what the form did not.
function makeLink(stage, button) {
  const form = button.closest(".share-composer")
  const field = form?.querySelector("#share-name")
  const adding = buttons.get(stage.document)
  const section = shareSection(stage)
  if (!form || !field || !adding || !section) return stage.refused(button)

  const name = field.value.trim()
  if (!name) return field.focus()
  if (form.querySelector("input[type=file]")?.files.length) return stage.refused(button)

  const device = form.querySelector(".share-composer__icons")
  const icon = form.querySelector("input[name='share[icon]']:checked")?.value
  const row = stage.copy(device ? `share-row-${icon}` : "share-row-person", { TEXT: name })?.firstElementChild
  const panel = stage.copy(device ? "share-device" : "share-invite", { TEXT: name })?.firstElementChild
  if (!row || !panel) return stage.refused(button)

  if (!device) {
    const preview = form.querySelector("[data-share-composer-target=preview]")
    const avatar = row.querySelector(".initials")
    if (preview && avatar) {
      avatar.textContent = preview.textContent
      avatar.className = avatar.className.replace(/\bwho-\S+/, "")
      preview.classList.forEach((tone) => tone.startsWith("who-") && avatar.classList.add(tone))
    }
  }

  // Working connections come first, then what still has to be set up, newest
  // first among those.
  const rows = [ ...section.querySelectorAll(".share-row") ]
  const waiting = rows.find((one) => one.querySelector(".dot--waiting"))
  if (waiting) waiting.before(row)
  else if (rows.length) rows.at(-1).after(row)
  else section.querySelector(".stack-2")?.append(row)

  form.replaceWith(adding)
  section.append(panel)
}

// The ✕ on the panel (and Escape, and a click beside it, which use it): the
// section as it is without the panel.
function closePanel(stage) {
  const panel = stage.document.querySelector("dialog.dialog--share")
  if (!panel) return

  panel.close()
  panel.remove()
}

// "Set it up from another device": the app answers with the panel showing the
// code in place of the address and the password.
function showSetup(stage, button) {
  const frame = stage.document.getElementById("share_setup")
  const code = stage.copy("share-setup-qr", { TEXT: stage.document.querySelector(".share-panel__title")?.textContent ?? "" })
  if (!frame || !code) return stage.refused(button)

  frame.replaceChildren(code)
}

// What the page answers by itself, with the copy's own front end: a press on one
// of these is let through to it, and only the link behind it is held back.
// "Try an experiment" opens the card it already holds, a run's row unfolds the
// panel it already holds, Cancel folds the card away again. Copy copies to a
// clipboard the stage has stood in for.
const ALONE = new Set([ "try", "exp-row", "exp-cancel", "copy" ])

// A run, started on the example. It starts the run the card offers and nothing
// else, so a card whose choices have been changed is one the example does not
// start; an empty card is one the app would not either.
function startRun(stage) {
  const field = stage.find("exp-input")
  const form = field?.form
  if (!form) return stage.refused(field)

  const text = field.value.trim()
  if (!text) return field.focus()

  const changed = [ ...form.querySelectorAll("input[type=radio]") ].some((radio) => radio.checked !== radio.defaultChecked)
  const rows = stage.document.querySelectorAll("#experiments .experiment")
  const row = stage.copy("experiment-row", { TEXT: text })
  const line = stage.copy("experiment-line")
  if (changed || !rows.length || !row || !line) return stage.refused(form)

  rows[rows.length - 1].after(row)
  stage.document.getElementById("experiment_line")?.replaceChildren(line)
  stage.find("exp-cancel")?.click()
}

function periodBox(stage) {
  return stage.document.querySelector("dialog.dialog")
}

function namesOf(marked) {
  return marked ? marked.dataset.tour.split(" ") : []
}

function pressed(stage, event) {
  const target = event.target
  const marked = target.closest?.("[data-tour]")
  const names = namesOf(marked)

  const press = names.map((name) => PRESSES[name]).find(Boolean)
  if (press) {
    stop(event)
    press(stage, marked)
    return
  }

  // A link the step lets the example follow (a day opens, back goes back).
  const hop = names.map((name) => stage.hops[name]).find(Boolean)
  if (hop) {
    stop(event)
    stage.go(hop)
    return
  }

  // The page answers these itself; what it must not do is follow the link.
  if (names.some((name) => ALONE.has(name))) {
    event.preventDefault()
    return
  }

  // On Profile only what a step marks answers: anything else there changes a
  // setting, an account or a device, which an example does not.
  if (stage.name === "profile" && target.closest?.("button, input[type=submit], summary")) {
    stop(event)
    stage.refused(target)
    return
  }

  const link = target.closest?.("a[href]")
  if (!link) return

  stop(event)
  // A day pressed while tagging was already answered by the press itself; its
  // link following it is not a second thing to say.
  if (!target.closest(".is-painting")) stage.refused(link)
}

// ---- tagging several days ----------------------------------------------------------------

// Press a day with a tag armed: the tag goes on, or comes off if the day has it.
// This is `tag_paint_controller`'s own rule, without its request.
function paintFirst(stage, event, dragging) {
  const found = paintable(event)
  if (!found) return

  stop(event)
  dragging.on = true
  dragging.painted = new Set([ found.cell.dataset.day ])
  tag(stage, found, "toggle")
}

// Drag across more days: tags go on and never come off, so a slip of the hand
// cannot strip a fortnight.
function paintMore(stage, event, dragging) {
  if (!dragging.on) return

  const found = paintable(event)
  if (!found || dragging.painted.has(found.cell.dataset.day)) return

  dragging.painted.add(found.cell.dataset.day)
  tag(stage, found, "add")
}

// A day, in a Diary whose tray has a tag armed.
function paintable(event) {
  const cell = event.target.closest?.("[data-tag-paint-target=cell]")
  const layout = cell?.closest("[data-controller~=tag-paint]")
  if (!cell || !cell.dataset.day || !layout?.classList.contains("is-painting")) return null

  const armed = [ ...layout.querySelectorAll("[data-tag-paint-target=arm][aria-pressed=true]") ]
  return armed.length ? { cell, armed } : null
}

function tag(stage, { cell, armed }, mode) {
  const names = armed.map((chip) => chip.textContent.trim())
  const present = new Set(
    [ ...cell.querySelectorAll(".day-cell__tags .tag-chip > span:first-child") ].map((name) => name.textContent.trim())
  )
  const removing = mode === "toggle" && names.every((name) => present.has(name))

  armed.forEach((chip, i) => {
    const name = names[i]
    if (removing) takeOff(cell, chip, name)
    else if (!present.has(name)) putOn(stage, cell, chip, name)
  })
}

// A tagged day has a row of chips, the small picker that goes with it, and
// nothing else a bare day lacks. Both come from the copy's own template.
function putOn(stage, cell, chip, name) {
  const title = cell.querySelector(".day-cell__open")?.getAttribute("aria-label")?.split(",")[0] || ""
  const piece = stage.copy("tag-block", { TAG: name, DAY: cell.dataset.day, TITLE: title })
  if (!piece) return

  const row = piece.querySelector(".day-cell__tags")
  const tags = cell.querySelector(".day-cell__tags")
  if (tags) {
    tags.insertBefore(row.querySelector(".tag-chip"), tags.querySelector(".day-cell__tag-add"))
  } else {
    cell.querySelector(".day-cell__row").after(row)
    cell.append(piece.querySelector(".popover"))
  }
  pill(cell, chip)?.setAttribute("aria-pressed", "true")
}

function takeOff(cell, chip, name) {
  const mine = [ ...cell.querySelectorAll(".day-cell__tags .tag-chip") ]
    .find((one) => one.firstElementChild?.textContent.trim() === name)
  mine?.remove()
  pill(cell, chip)?.setAttribute("aria-pressed", "false")

  // A day with no tag left is a bare day again: no row, no picker.
  if (!cell.querySelector(".day-cell__tags .tag-chip")) {
    cell.querySelector(".day-cell__tags")?.remove()
    cell.querySelector(":scope > .popover")?.remove()
  }
}

// The picker's button for this tag, the one the app reads to know a day has it.
function pill(cell, chip) {
  return cell.querySelector(`.popover [data-tag-id="${chip.dataset.tagId}"]`)
}
