import { Controller } from "@hotwired/stimulus"

// "Your device is on New York time." (SPEC §7.6). The server knows which
// clock Diaberry expects; only the browser knows the device's. So the card
// arrives hidden and this decides: compared by offset now, not by name —
// Oslo and Berlin are one clock, and nobody should be asked about it.
//
// Not now is remembered per device zone in a cookie, so the card stays away
// on this device until its zone changes again. It fetches nothing.
const COOKIE = "tz_card"
const YEAR = 60 * 60 * 24 * 365

export default class extends Controller {
  static targets = ["title", "body", "go", "hour", "minute"]
  static values = { expected: String, url: String, title: String, body: String }

  connect() {
    this.zone = Intl.DateTimeFormat().resolvedOptions().timeZone
    if (!this.zone || !this.zone.includes("/")) return
    if (this.dismissed() || offset(this.zone) === offset(this.expectedValue)) return

    const city = this.zone.split("/").pop().replace(/_/g, " ")
    this.titleTarget.textContent = this.titleValue.replace("%{city}", city)
    this.bodyTarget.textContent = this.bodyValue.replace("%{city}", city)
    this.goTarget.href = this.urlValue.replace("__ZONE__", encodeURIComponent(this.zone))
    this.setHands()
    this.element.hidden = false
  }

  // Answered either way, it goes: the window is where the rest happens.
  go() {
    this.remember()
  }

  later() {
    this.remember()
    this.element.hidden = true
  }

  remember() {
    const secure = location.protocol === "https:" ? "; Secure" : ""
    document.cookie = `${COOKIE}=${encodeURIComponent(this.zone)}; path=/; max-age=${YEAR}; SameSite=Lax${secure}`
  }

  dismissed() {
    const entry = document.cookie.split("; ").find((part) => part.startsWith(`${COOKIE}=`))
    return entry ? decodeURIComponent(entry.slice(COOKIE.length + 1)) === this.zone : false
  }

  // The device's time on the glyph, as the design draws it.
  setHands() {
    const now = new Date()
    const minutes = now.getHours() * 60 + now.getMinutes()
    this.hourTarget.setAttribute("transform", `rotate(${((minutes % 720) / 2).toFixed(1)} 10 10)`)
    this.minuteTarget.setAttribute("transform", `rotate(${(now.getMinutes() * 6).toFixed(1)} 10 10)`)
  }
}

// Minutes east of UTC for a zone, now — the design's tzOff.
function offset(zone) {
  try {
    const parts = {}
    new Intl.DateTimeFormat("en-US", {
      timeZone: zone, hourCycle: "h23", year: "numeric", month: "2-digit", day: "2-digit",
      hour: "2-digit", minute: "2-digit"
    }).formatToParts(new Date()).forEach((part) => { parts[part.type] = part.value })
    const local = Date.UTC(+parts.year, +parts.month - 1, +parts.day, +parts.hour % 24, +parts.minute)
    return Math.round((local - Math.floor(Date.now() / 60000) * 60000) / 60000)
  } catch {
    return null
  }
}
