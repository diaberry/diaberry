// What the cursor does in each step (SPEC §8.13), by the step's key. Each is a
// short list of the verbs `tour_cursor` knows; the sentences it shows come from
// the server (`says`), and what it points at is found by the names the saved
// screens carry (`data-tour`), when its moment arrives.
//
// Everything a script presses is pressed the way a person would press it, and
// answered by `tour_fakes` the way it answers a person.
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
  }
}
