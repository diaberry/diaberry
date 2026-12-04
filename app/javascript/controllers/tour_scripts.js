// What the cursor does in each step (SPEC §8.13), by the step's key. Each is a
// short list of the verbs `tour_cursor` knows; the sentences it shows come from
// the server (`says`), and what it points at is found by the names the saved
// screens carry (`data-tour`), when its moment arrives.
//
// Everything a script presses is pressed the way a hand would press it, and
// answered by `tour_fakes`, which is the only thing that answers a press on the
// copy: the screen stays locked, so only the cursor presses it.

// ---- reading a day's plots ---------------------------------------------------------------
//
// A day's charts are drawn to a thousand-unit width with the day across all of
// it but a gutter for the axis, and the readout under the pointer is the real
// controller's. These find where on the screen a moment of the day is, and what
// the readout says there, so the label can say it too.
const GUTTER = 46
const PLOT = 954
const WIDTH = 1000

function charts(stage) {
  return stage.document.querySelector("[data-controller~=chart-scrub]")
}

// What the page carries for the charts to read, as the server wrote it.
function series(stage, name) {
  return JSON.parse(charts(stage).dataset[`chartScrub${name}Value`])
}

// The point on a plot (an `<svg>`) for a minute of the day, in host coordinates;
// the middle of its height unless `y` says (a fraction).
function onPlot(stage, plot, minute, y = 0.5) {
  const length = series(stage, "Day").length || 1440
  const x = (GUTTER + (minute / length) * PLOT) / WIDTH
  return stage.centre(plot, x, y)
}

// The lowest dot on the glucose line: the one lowest on the screen.
function lowestDot(stage) {
  const dots = [ ...stage.find("chart-glucose").querySelectorAll("circle:not(.end-circle)") ]
  return dots.reduce((low, dot) => (!low || +dot.getAttribute("cy") > +low.getAttribute("cy") ? dot : low), null)
}

// What the glucose readout says at the lowest dot: put the pointer there and
// read it, and take the pointer away again before anything is drawn. The label
// then says exactly what the card will.
function readLowest(stage) {
  const plot = stage.find("chart-glucose")
  const dot = lowestDot(stage)
  if (!plot || !dot) return { time: "", value: "" }

  stage.hover(plot, stage.local(stage.centre(dot)))
  const block = plot.closest("[data-chart]")
  const read = {
    time: block.querySelector("[data-chart-tip-time]").textContent,
    value: block.querySelector("[data-chart-tip-value]").textContent
  }
  stage.unhover()
  return read
}

// Lunch is the highest carbs on board in the middle of the day; the board is
// read half an hour after it, with insulin and carbs both still working.
function afterLunch(stage) {
  const lunch = series(stage, "Onboard")
    .filter(([ minute ]) => minute >= 660 && minute <= 900)
    .reduce((best, sample) => (!best || (sample[2] ?? 0) > (best[2] ?? 0) ? sample : best), null)
  return (lunch ? lunch[0] : 780) + 30
}

// ---- reading Patterns --------------------------------------------------------------------

// The part of the day with the lowest time in range, which is the one the label
// names. A part with no readings says "—" and is not in the running.
function weakest(stage) {
  let low = null
  for (const tile of stage.all("part")) {
    const share = parseInt(tile.querySelector(".part-tile__tir")?.textContent, 10)
    if (!Number.isNaN(share) && (!low || share < low.share)) low = { tile, share }
  }
  return low?.tile
}

// A tag's row: found by the link that hides its days.
const tagRow = (stage, hook) => stage.find(hook)?.closest(".tag-row")

// What a tag's row says: time in range on its days, and on the rest.
function readTag(row) {
  const other = row?.querySelector(".tag-row__other")?.textContent.match(/\d+%/)
  return { tagged: row?.querySelector(".tag-row__tir")?.textContent.trim() ?? "", other: other?.[0] ?? "" }
}

// The figure at the top: time in range for the days the page counts.
const figure = (stage) => stage.find("figure")?.textContent.trim() ?? ""

const say = (text, words) => text.replace(/%\{(\w+)\}/g, (all, key) => words[key] ?? all)

export default {
  // 1. The Diary: look at a day, look back a month, tag a day.
  diary(a, { stage, says }) {
    // The days run oldest to newest and the last is today; a week back is
    // the eighth from the end.
    const day = () => stage.all("day").at(-8)

    a.wait(400)

    // The quick look opens above the tile, so the cursor rests near its top.
    a.point(day, {
      fy: 0.12, cap: says.hover, hold: 2700,
      on: (tile, point) => stage.hover(tile, point),
      off: () => stage.unhover()
    })

    a.tap(() => stage.find("period"), { cap: says.period, hold: 900 })
    a.tap(() => stage.find("month"), { cap: says.month, hold: 700, clear: "dialog" })
    a.tap(() => stage.find("save"), { cap: says.save, hold: 700, clear: "dialog" })
    a.wait(600)

    a.tap(() => stage.find("pen"), { cap: says.pen, hold: 1000 })
    a.tap(() => stage.find("sick"), { cap: says.pick, hold: 800 })

    // A month is taller than the screen: down to the day, and back up.
    a.scrollTo(day, 1000)
    a.tap(day, { fy: 0.3, cap: says.tap, act: (tile, point) => stage.press(tile, point), hold: 1200 })
    a.scrollToTop(1000)
    a.tap(() => stage.find("done"), { cap: says.done, hold: 1800 })

    a.away()
    a.end()
  },

  // 2. A single day: open the seventeenth, then read the glucose line, a
  // temporary target, and the insulin and carbs still working.
  day(a, { stage, says }) {
    // Today is the last tile, then yesterday: the seventeenth is the third.
    const tile = () => stage.all("day").at(-3)
    const glucose = () => stage.find("chart-glucose")
    const board = () => stage.find("chart-board")
    // The first pill from the left is the target set during the night.
    const target = () => stage.all("chart-adjustment")
      .sort((a, b) => a.getBoundingClientRect().left - b.getBoundingClientRect().left)[0]
    let low = { time: "", value: "" }

    // Pointing at a plot is hovering it, and moving off it is leaving it.
    const reading = { on: (el, point) => stage.hover(el, point), off: () => stage.unhover() }

    a.scrollTo(tile, 1400)
    a.tap(tile, { fy: 0.6, cap: says.open, hold: 300 })
    a.hide()
    a.wait(400)

    a.run(() => { low = readLowest(stage) })
    a.point(glucose, {
      pt: () => stage.centre(lowestDot(stage)), hold: 3400,
      cap: () => say(says.low, low), ...reading
    })
    a.point(target, { hold: 3200, side: [ "ld", "ru", "lu" ], cap: says.target, ...reading })
    a.point(board, {
      pt: (plot) => onPlot(stage, plot, afterLunch(stage)), hold: 3400, cap: says.board, ...reading
    })

    a.end()
  },

  // 3. Patterns: what stands out, one change to try, the day in four parts, what
  // the tags explain, and the stress days left out.
  patterns(a, { stage, says }) {
    const first = () => stage.all("exp-row")[0]
    const field = () => stage.find("exp-input")
    const stress = () => tagRow(stage, "hide-stress")
    const exercise = () => tagRow(stage, "hide-exercise")
    let before = ""

    a.wait(300)
    a.point(() => stage.find("top"), { fx: 0.2, cap: says.top, hold: 2000 })
    a.point(() => stage.find("panel"), { fx: 0.3, fy: 0.25, cap: says.panel, hold: 2000 })

    // The app answers with the claim open on the days it was worked out from.
    a.tap(() => stage.find("pattern-open"), { fx: 0.35, cap: says.open, hold: 2600 })

    a.scrollTo(() => stage.find("try"), 1300)
    a.tap(() => stage.find("try"), { cap: says.try, hold: 1200 })
    a.tap(field, { fx: 0.3, cap: says.write, hold: 200 })
    a.type(says.typed, (text) => stage.fill(field(), text))
    a.tap(() => stage.find("exp-save"), { cap: says.start, hold: 1500 })

    // A finished run opens onto how it went, and what can be done with it.
    a.scrollTo(first, 1200)
    a.tap(first, { fx: 0.3, cap: says.finished, hold: 3400 })

    a.scrollTo(() => stage.find("part")?.parentElement, 1300)
    a.point(() => weakest(stage), {
      fx: 0.4, hold: 2800,
      cap: () => say(says.part, { part: weakest(stage)?.querySelector(".part-tile__label").textContent.trim().toLowerCase() })
    })

    a.scrollTo(() => stress()?.parentElement, 1300)
    a.point(stress, { fx: 0.45, hold: 2200, cap: () => say(says.stress, readTag(stress())) })
    a.point(exercise, { fx: 0.45, hold: 1800, cap: () => say(says.exercise, readTag(exercise())) })

    // Hiding the days is a visit, and the app answers with the figure again.
    a.run(() => { before = figure(stage) })
    a.tap(() => stage.find("hide-stress"), { hold: 1000, cap: says.hide })
    a.hide()
    a.scrollToTop(1000)
    a.wait(600)
    a.point(() => stage.find("figure"), {
      hold: 3200,
      cap: () => (parseInt(figure(stage), 10) > parseInt(before, 10) ? say(says.after, { now: figure(stage), before }) : "")
    })

    a.end()
  },

  // 4. Therapy: open a setting, write one change down with the reason, and see it
  // on the timeline.
  therapy(a, { stage, says }) {
    const why = () => stage.find("why")

    a.wait(300)
    a.tap(() => stage.find("section-open"), { fx: 0.3, cap: says.devices, hold: 800 })
    a.tap(() => stage.find("row-open"), { fx: 0.3, cap: says.row, hold: 900 })
    a.tap(() => stage.find("switch"), { cap: says.copy, hold: 800 })
    a.tap(why, { fx: 0.3, cap: says.why, hold: 200 })
    a.type(says.typed, (text) => stage.fill(why(), text))

    // The app answers with the change on its timeline.
    a.tap(() => stage.find("record"), { cap: says.save, hold: 900 })
    a.hide()
    a.scrollTo(() => stage.find("timeline"), 1400)
    a.point(() => stage.find("entry-first"), { fx: 0.3, cap: says.timeline, hold: 3200 })

    a.end()
  },

  // 5. Appointments: a question, ticked off, what the care team said, the visit
  // kept, and the visits before it.
  appointments(a, { stage, says }) {
    const asking = () => stage.find("ask-input")
    const telling = () => stage.find("said-input")
    const earlier = () => stage.all("archive-row").at(-1)

    a.wait(300)
    a.tap(asking, { fx: 0.3, cap: says.ask, hold: 200 })
    a.type(says.typed_question, (text) => stage.fill(asking(), text))
    a.tap(() => stage.find("ask-add"), { cap: says.add, hold: 1000 })
    a.tap(() => stage.find("ask-check"), { cap: says.tick, hold: 1100 })

    a.tap(telling, { fx: 0.3, cap: says.said, hold: 200 })
    a.type(says.typed_said, (text) => stage.fill(telling(), text))
    a.point(() => stage.find("test"), { cap: says.test, hold: 2800 })

    // The app answers with the visit kept, and the list empty again.
    a.tap(() => stage.find("keep"), { cap: says.keep, hold: 1400 })
    a.scrollTo(earlier, 1300)
    a.point(earlier, { fx: 0.4, cap: says.archive, hold: 2600 })

    a.end()
  },

  // 6. Reports: one click for the clinic, or choose what goes in it (add the
  // Diary); make it, see it, and back to the list with the new one on it.
  reports(a, { stage, says }) {
    const newest = () => stage.all("made")[0]

    a.wait(300)
    a.point(() => stage.find("preset"), { fx: 0.3, fy: 0.35, cap: says.point, hold: 900 })
    a.tap(() => stage.find("details-open"), { cap: says.detail, hold: 700 })
    a.tap(() => stage.find("diary-on"), { cap: says.diary, hold: 1000 })

    // The app answers with the report itself, a page of its own.
    a.tap(() => stage.find("make"), { cap: says.make, hold: 600 })
    a.hide()
    a.run(() => stage.settled())
    a.scrollToTop(800)
    a.point(() => stage.find("pdf"), { cap: says.ready, hold: 2600 })

    a.tap(() => stage.find("back"), { cap: says.back, hold: 500 })
    a.hide()
    a.run(() => stage.settled())
    a.wait(500)
    a.scrollTo(newest, 1300)
    a.point(newest, { fx: 0.4, cap: says.kept, hold: 2600 })

    a.end()
  },

  // 7. Sharing: add a person, make their link, copy it; then add a device and set
  // it up from its address or a QR code.
  sharing(a, { stage, says }) {
    const name = () => stage.find("share-name")
    const closePanel = () => a.tap(() => stage.find("share-close"), { cap: "", hold: 500 })

    a.wait(300)
    a.tap(() => stage.find("add-person"), { cap: says.person, hold: 900 })
    a.tap(name, { fx: 0.3, cap: says.name, hold: 200 })
    a.type(says.typed_person, (text) => stage.fill(name(), text))
    a.tap(() => stage.find("make-link"), { cap: says.link, hold: 1300 })
    a.tap(() => stage.find("copy"), { cap: says.copy, hold: 1300, clear: "dialog" })
    closePanel()
    a.wait(800)

    a.tap(() => stage.find("add-device"), { cap: says.device, hold: 900 })
    a.tap(() => stage.find("tile-tablet"), { cap: says.tablet, hold: 900 })
    a.tap(name, { fx: 0.3, cap: says.device_name, hold: 200 })
    a.type(says.typed_device, (text) => stage.fill(name(), text))
    a.tap(() => stage.find("make-link"), { cap: says.device_link, hold: 1300 })
    a.tap(() => stage.find("copy"), { cap: says.device_copy, hold: 1100, clear: "dialog" })
    a.tap(() => stage.find("setup-open"), { cap: says.setup, hold: 900, clear: "dialog" })
    a.point(() => stage.find("qr-code"), { fx: 0.9, fy: 0.5, cap: says.qr, hold: 2400, clear: "dialog" })
    closePanel()
    a.wait(1000)

    a.end()
  }
}
