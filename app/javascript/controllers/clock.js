// A minute of the local day, written the way the server's `Clock.time` writes
// it (SPEC §4.9): "7:05 am" or "07:05". The two must agree to the character —
// the scrub bar and the hover card sit beside text the server rendered.
//
// Not a controller: the day's charts and the hour-by-hour tooltip both read
// the time, and neither owns it.

const DAY = 1440

export function clock(minute, format = "12h") {
  // Past the end of the day wraps round, but exactly 1440 is the end of this
  // one: "12:00 am" or "24:00", where a slot that runs to midnight stops.
  const wrapped = minute === DAY ? DAY : ((minute % DAY) + DAY) % DAY
  const hour = Math.floor(wrapped / 60)
  const minutes = String(wrapped % 60).padStart(2, "0")

  if (format === "24h") return `${String(hour).padStart(2, "0")}:${minutes}`

  const meridiem = hour % 24 < 12 ? "am" : "pm"
  const display = hour % 12 === 0 ? 12 : hour % 12
  return `${display}:${minutes} ${meridiem}`
}
