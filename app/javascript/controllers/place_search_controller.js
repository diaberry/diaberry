import { Controller } from "@hotwired/stimulus"
import { clock } from "controllers/clock"

// The time zone window's search (SPEC §8.8). Every place was rendered into
// the page by the server, with each zone's offset now and its difference from
// home; this filters them as the person types and builds the result rows as
// links that re-render the window's frame. It fetches nothing.
//
// The ranking is the design's: cities starting with the text, then countries
// starting with it, then cities with it anywhere, ten at most.
const DAY = 1440
const LIMIT = 10
const CITY_START = 6
const COUNTRY_START = 8

export default class extends Controller {
  static targets = ["input", "recent", "results", "none"]
  static values = {
    // [name, region or "Oslo time", zone, city, kind]
    places: { type: Array, default: [] },
    offsets: { type: Object, default: {} },
    deltas: { type: Object, default: {} },
    // The window's address with __ZONE__ and __CITY__ to fill in.
    url: String,
    clock: { type: String, default: "12h" }
  }

  connect() {
    this.index = this.placesValue.map((place) => ({ place, key: normalize(place[0]) }))
  }

  filter() {
    const query = normalize(this.inputTarget.value.trim())
    if (!query) return this.showRecent()

    const cities = this.index.filter((entry) => entry.place[4] === "city")
    const starts = cities.filter((entry) => entry.key.startsWith(query)).slice(0, CITY_START)
    const countries = this.index.filter((entry) => entry.place[4] === "country" && entry.key.startsWith(query))
                                .slice(0, COUNTRY_START)
    const inside = cities.filter((entry) => !entry.key.startsWith(query) && entry.key.includes(query))
    const shown = [...starts, ...countries, ...inside].slice(0, LIMIT)

    this.recentTarget.hidden = true
    this.resultsTarget.replaceChildren(...shown.map((entry) => this.row(entry.place)))
    this.resultsTarget.hidden = shown.length === 0
    this.noneTarget.hidden = shown.length > 0
  }

  showRecent() {
    this.recentTarget.hidden = false
    this.resultsTarget.hidden = true
    this.resultsTarget.replaceChildren()
    this.noneTarget.hidden = true
  }

  row([name, sub, zone, city]) {
    const link = document.createElement("a")
    link.className = "tz-place"
    link.href = this.urlValue.replace("__ZONE__", encodeURIComponent(zone))
                              .replace("__CITY__", encodeURIComponent(city))

    const left = span("tz-place__name", span(null, name), span("tz-place__sub", sub))
    const right = span("tz-place__time", span(null, this.now(zone)),
                       span("tz-place__delta", this.deltasValue[zone] ?? ""))
    link.append(left, right)
    return link
  }

  // What the clock there reads now, from its offset.
  now(zone) {
    const date = new Date()
    const minutes = date.getUTCHours() * 60 + date.getUTCMinutes() + (this.offsetsValue[zone] ?? 0)
    return clock(((minutes % DAY) + DAY) % DAY, this.clockValue)
  }
}

function normalize(text) {
  return text.normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase()
}

function span(className, ...children) {
  const element = document.createElement("span")
  if (className) element.className = className
  element.append(...children)
  return element
}
