// What a day's numbers say at a minute: the pure half of reading a day. No DOM,
// no Stimulus — each function takes the series it reads and a minute, and gives
// back a value. The desktop's `chart_scrub_controller` and the phone's
// `day_phone_controller` both read through here, so the two cannot disagree
// about what was on board at 9:40 or what the clock said.
//
// Every number was rendered into the page by the server; nothing here fetches.
// Minutes are elapsed ones, from the day's first moment (SPEC §4.4, §8.3): the
// time a card writes is read off the day's segments, with the date after it
// when the wall clock was on another one. `controllers/clock.js` stays the only
// place a minute becomes text.
import { clock } from "controllers/clock"

const MINUTES = 1440
const VERY_LOW_MGDL = 54
const VERY_HIGH_MGDL = 250
const MGDL_PER_MMOL = 18.0182

// The sample nearest a minute, or null on a day with none.
export function nearestReading(readings, minute) {
  let best = null
  let distance = Infinity
  for (const sample of readings) {
    const gap = Math.abs(sample[0] - minute)
    if (gap < distance) {
      distance = gap
      best = sample
    }
  }
  return best
}

// The sample nearest a minute, but only if it is within `reach` minutes of it.
// What a finger on the phone's chart reads: past the reach there is nothing, and
// "nothing" is a sensor gap, not the nearest thing there was.
export function nearestWithin(samples, minute, reach) {
  const best = nearestReading(samples, minute)
  return best && Math.abs(best[0] - minute) <= reach ? best : null
}

// Units given up to and including a minute: "6.1 U so far".
export function bolusUnitsUntil(boluses, minute) {
  return boluses
    .filter((sample) => sample[0] <= minute)
    .reduce((total, sample) => total + sample[1], 0)
}

// Units of basal delivered up to a minute, across the segments that cover it.
export function basalUnitsUntil(basals, minute) {
  return basals.reduce((total, [start, length, rate]) => {
    return total + (rate * Math.max(0, Math.min(minute, start + length) - start)) / 60
  }, 0)
}

// Units given within `window` minutes either side of one.
export function bolusUnitsNear(boluses, minute, window) {
  return boluses
    .filter((sample) => Math.abs(sample[0] - minute) <= window)
    .reduce((total, sample) => total + sample[1], 0)
}

// The stretch of basal that covers a minute, or undefined between segments.
export function basalSegment(basals, minute) {
  return basals.find((sample) => minute >= sample[0] && minute < sample[0] + sample[1])
}

// The loop's own numbers at a minute. A continuous curve, so the value is read
// between the two samples the minute sits between rather than snapped to one.
// A grid point the loop was silent at holds a null, so the two neighbours are
// not always both there: with one of them missing the other still answers, but
// only within half a step of it — past that the honest answer is nothing.
export function onBoardAt(series, minute) {
  if (!series.length) return null
  if (series.length === 1) return series[0][1] === null ? null : onBoardPoint(series[0])

  const step = series[1][0] - series[0][0]
  const first = series[0][0]
  const last = series[series.length - 1][0]
  const at = Math.min(last, Math.max(first, minute))
  const index = Math.min(series.length - 2, Math.max(0, Math.floor((at - first) / step)))

  const [t0, iob0, cob0] = series[index]
  const [t1, iob1, cob1] = series[index + 1]

  if (iob0 === null && iob1 === null) return null
  if (iob0 === null) return at >= t1 - step / 2 ? onBoardPoint(series[index + 1]) : null
  if (iob1 === null) return at <= t0 + step / 2 ? onBoardPoint(series[index]) : null

  const span = t1 - t0
  const fraction = span > 0 ? (at - t0) / span : 0
  // COB can be missing where IOB is not — a loop that reports insulin and says
  // nothing about carbs. Interpolating from a null would read as zero.
  const cob = cob0 === null || cob1 === null ? null : cob0 + (cob1 - cob0) * fraction

  return { iob: iob0 + (iob1 - iob0) * fraction, cob: cob }
}

function onBoardPoint(sample) {
  return { iob: sample[1], cob: sample[2] ?? null }
}

// The last adjustment to have started wins, the way the lane itself reads it:
// presets are activated one on top of another, and the newest is in force.
export function adjustmentAt(adjustments, minute) {
  let best = null
  for (const [from, to, name] of adjustments) {
    if (minute >= from && minute < to && (best === null || from >= best[0])) {
      best = [from, name]
    }
  }
  return best?.[1] ?? null
}

// Minutes from this date's own midnight on the wall at an elapsed minute:
// negative while the clock still read the day before, past 1440 once it read
// the next.
export function wall(day, minute) {
  const segments = day.segments ?? [[0, 0]]
  let segment = segments[0]
  for (const candidate of segments) {
    if (candidate[0] <= minute) segment = candidate
    else break
  }
  return segment[1] + (minute - segment[0])
}

// "9:00 pm · 1 Jan" where the clock was on another date (the design's dclk).
export function time(day, minute, format) {
  const at = wall(day, minute)
  const text = clock(((at % MINUTES) + MINUTES) % MINUTES, format)
  const offset = Math.floor(at / MINUTES)
  const date = offset === 0 ? null : day.dates?.[offset]
  return date ? `${text} · ${date}` : text
}

// The range a value fell in, by the same thresholds `Glucose::Buckets` has.
export function tone(mgdl, low, high) {
  if (mgdl < VERY_LOW_MGDL) return "vlow"
  if (mgdl < low) return "low"
  if (mgdl <= high) return "target"
  if (mgdl <= VERY_HIGH_MGDL) return "high"
  return "vhigh"
}

export function formatGlucose(mgdl, mmol) {
  if (!mmol) return String(Math.round(mgdl))
  return (mgdl / MGDL_PER_MMOL).toFixed(1)
}

// The loop's net insulin on board goes below zero, so this one renders a minus
// sign — the typographic one, not the hyphen toFixed hands back.
export function units(value) {
  return value.toFixed(2).replace("-", "−")
}
