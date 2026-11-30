// What the cursor does in each step (SPEC §8.13), by the step's key. Each is a
// short list of the verbs `tour_cursor` knows; the sentences it shows come from
// the server (`says`), and what it points at is found by the names the saved
// screens carry (`data-tour`), when its moment arrives.
//
// Everything a script presses is pressed the way a person would press it, and
// answered by `tour_fakes` the way it answers a person.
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
  }
}
