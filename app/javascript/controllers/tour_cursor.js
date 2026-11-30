// Plays a step's script (SPEC §8.13): a cursor that glides to things on the saved
// screen, a label beside it that says what it is doing, and the press.
//
// A script is a short list of what the cursor does, one thing after another
// (`tour_scripts.js`); this runs it. Nothing here knows what a screen is. It
// looks a thing up *when its moment comes*, through the stage, so a screen that
// has changed in between (the period box opened, the Diary swapped for the month)
// is no trouble, and it moves the cursor and presses by sending the same events
// a hand would, which is why the real front end answers.
//
// It holds no sentences: the script is handed them, drawn by the server.
const GLIDE_MS = 1300 // the glide itself is 1.25 s in the stylesheet; a beat to land
const GLIDE_STILL_MS = 400 // without the glide there is nothing to wait for
const PRESS_MS = 170
const LEAD_MS = 500
const ARRIVE = { x: 170, y: 130 } // where it first appears, away from what it points at

export default class Cursor {
  // `avoid` is the step's card: the label never goes where it would be under it.
  constructor({ cursor, ripple, caption, stage, avoid }) {
    this.cursor = cursor
    this.ripple = ripple
    this.caption = caption
    this.stage = stage
    this.avoid = avoid
    this.reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches
    this.live = false
    this.timers = new Set()
    this.sleepers = new Set()
    this.sides = null
    this.clear = null
  }

  // Runs what `build` lists. Resolves true when it has all been done, false when
  // it was stopped (by `cancel`) before the end.
  async play(build) {
    const moves = []
    build(this.#verbs(moves))

    this.live = true
    this.cursor.hidden = false
    if (!(await this.#sleep(LEAD_MS))) return false

    for (const move of moves) {
      await move()
      if (!this.live) return false
    }

    this.live = false
    return true
  }

  // Stops where it is and takes the cursor away. Safe to call when nothing plays.
  cancel() {
    this.live = false
    this.timers.forEach((timer) => clearTimeout(timer))
    this.timers.clear()
    this.sleepers.forEach((wake) => wake(false))
    this.sleepers.clear()
    this.#say("")
    this.#show(false)
    this.cursor.hidden = true
    this.stage.unhover()
  }

  // ---- what a script can say ---------------------------------------------------------------
  //
  //   wait(ms)                  do nothing for a while
  //   run(fn)                   do something that is not the cursor's (fn may return a promise)
  //   cap(text) / hide()        the label by the cursor; the cursor and label gone
  //   away()                    drift off to the side and go
  //   scrollTo(get, ms)         bring something into view
  //   type(text, apply)         a letter at a time: apply(textSoFar)
  //   tap(get, options)         glide to it, press it, and rest a moment
  //   point(get, options)       the same without the press
  //   end()                     the last thing
  //
  // `get` is a function that finds the thing, called when its moment arrives.
  // tap/point options:
  //   cap      the label while it is there      hold   how long it rests after (ms, 900)
  //   fx, fy   where on it, as a fraction (the middle)       pt(el) a point of your own
  //   on(el, point) / off()   something to do while pointing at it (hover it, un-hover it)
  //   act(el, point)          a press that needs more than a click
  //   side     which sides the label may take, best first: l/r then d/u of the cursor
  //   clear    the name of a dialog the label must stay outside
  #verbs(moves) {
    const add = (move) => moves.push(move)
    let shown = false

    const verbs = {
      wait: (ms) => add(() => this.#sleep(ms)),
      run: (fn) => add(() => fn()),
      cap: (text) => add(() => this.#say(text)),

      hide: () => {
        add(async () => {
          this.#say("")
          this.#show(false)
          await this.#sleep(400)
        })
        shown = false
      },

      away: () => {
        add(async () => {
          this.#say("")
          this.#put({ x: window.innerWidth * 0.62, y: window.innerHeight * 0.3 })
          if (!(await this.#sleep(900))) return
          this.#show(false)
          await this.#sleep(300)
        })
        shown = false
      },

      scrollTo: (get, ms = 1200) => {
        add(async () => {
          const target = get()
          if (target) this.stage.scrollTo(target, !this.reduced)
          await this.#sleep(this.reduced ? 0 : ms)
        })
      },

      scrollToTop: (ms = 1000) => {
        add(async () => {
          this.stage.scrollToTop(!this.reduced)
          await this.#sleep(this.reduced ? 0 : ms)
        })
      },

      type: (text, apply) => {
        add(async () => {
          for (let i = 1; i <= text.length; i++) {
            if (!(await this.#sleep(60))) return
            apply(text.slice(0, i))
          }
          await this.#sleep(500)
        })
      },

      tap: (get, options = {}) => {
        const first = !shown
        shown = true
        add(() => this.#tap(get, options, first))
      },

      end: () => {
        add(() => {
          this.#say("")
          this.#show(false)
        })
      }
    }

    verbs.point = (get, options) => verbs.tap(get, { ...options, click: false })
    return verbs
  }

  async #tap(get, o, first) {
    const where = (target) => (o.pt ? o.pt(target) : this.#centre(target, o.fx, o.fy))
    const target = get()

    // Out of the way of the edges: bring it in, and keep aiming as the page moves.
    if (target && this.stage.offscreen(target)) {
      this.stage.scrollTo(target, !this.reduced)
      const aim = () => {
        const now = get()
        if (now) this.#put(where(now))
      }
      ;[ 350, 700, 1050 ].forEach((ms) => this.#later(ms, aim))
    }

    this.sides = o.side ? [].concat(o.side) : null
    this.clear = o.clear || null
    if (o.cap != null) this.#say(o.cap)

    if (first) {
      if (!(await this.#sleep(60))) return
      const there = get()
      if (there) {
        const p = where(there)
        this.#put({ x: p.x + ARRIVE.x, y: p.y + ARRIVE.y }, true)
        this.#show(true)
      }
      if (!(await this.#sleep(80))) return
    }

    const arriving = get()
    if (arriving) this.#put(where(arriving))
    if (!(await this.#sleep(this.reduced ? GLIDE_STILL_MS : GLIDE_MS))) return

    const here = get()
    if (o.on && here) o.on(here, this.stage.local(where(here)))

    if (o.click !== false) {
      this.#press()
      if (!(await this.#sleep(PRESS_MS))) return

      const pressed = get()
      if (pressed) {
        if (o.act) o.act(pressed, this.stage.local(where(pressed)))
        else this.stage.click(pressed)
      }
      // A press can ask for another screen (Save, in the period box); what comes
      // next is on that one.
      await this.stage.settled()
      if (!this.live) return
    }

    if (!(await this.#sleep(o.hold ?? 900))) return
    o.off?.()
  }

  // ---- the cursor itself -------------------------------------------------------------------

  #centre(element, fx, fy) {
    const box = this.stage.box(element)
    return { x: box.left + box.width * (fx ?? 0.5), y: box.top + box.height * (fy ?? 0.5) }
  }

  // The glide is the stylesheet's, so that it survives the instant jump an
  // arrival uses.
  #put(point, instant = false) {
    this.#place(point)
    if (instant) this.cursor.style.transition = "none"
    this.cursor.style.transform = `translate3d(${Math.round(point.x)}px,${Math.round(point.y)}px,0)`
    if (instant) {
      void this.cursor.offsetWidth
      this.cursor.style.transition = ""
    }
  }

  #show(on) {
    this.cursor.classList.toggle("is-on", on)
  }

  #press() {
    this.ripple.classList.remove("go")
    void this.ripple.offsetWidth
    this.ripple.classList.add("go")
  }

  #say(text) {
    if (text) {
      this.caption.textContent = text
      this.caption.classList.add("is-on")
    } else {
      this.caption.classList.remove("is-on")
    }
  }

  // The label sits beside the cursor: r/l is right or left of it, d/u below or
  // above. It takes the first side the target asked for (a tooltip is about to
  // open on the other), then the usual ones, that leaves the whole label on the
  // screen. Beside a dialog it goes just outside it, level with the cursor, so
  // that it never covers what the dialog says.
  #place(point) {
    const cap = this.caption
    const w = cap.offsetWidth || 260
    const h = cap.offsetHeight || 44
    const W = window.innerWidth
    const H = window.innerHeight
    const margin = 12

    const card = this.avoid && !this.avoid.hidden ? this.avoid.getBoundingClientRect() : null
    const clearOfCard = (x0, y0) =>
      !card || x0 + w < card.left - margin || x0 > card.right + margin || y0 + h < card.top - margin || y0 > card.bottom + margin
    const inside = (x0, y0) =>
      x0 >= margin && x0 + w <= W - margin && y0 >= margin && y0 + h <= H - margin && clearOfCard(x0, y0)
    const usual = (point.x > W - 340 ? "l" : "r") + (point.y > H - 110 ? "u" : "d")
    const sides = [].concat(this.sides || [], usual, "rd", "ld", "ru", "lu")
    const spot = (side) => ({
      x0: side[0] === "l" ? point.x - 18 - w : point.x + 20,
      y0: side[1] === "u" ? point.y - 2 - h : point.y + 22
    })

    cap.style.left = ""
    cap.style.right = ""

    let pick = null
    const around = this.clear ? this.stage.find(this.clear) : null
    if (around) {
      const box = this.stage.box(around)
      for (const side of sides) {
        const s = spot(side)
        const x0 = side[0] === "l" ? Math.min(s.x0, box.left - 16 - w) : Math.max(s.x0, box.left + box.width + 16)
        if (!inside(x0, s.y0)) continue

        pick = side
        if (side[0] === "l") cap.style.right = `${point.x + 22 - (x0 + w)}px`
        else cap.style.left = `${x0 - point.x}px`
        break
      }
    }

    pick ||= sides.find((side) => { const s = spot(side); return inside(s.x0, s.y0) }) || usual
    cap.dataset.side = pick
  }

  // ---- time --------------------------------------------------------------------------------

  // Resolves true after `ms`, or false at once if the script is stopped.
  #sleep(ms) {
    return new Promise((resolve) => {
      if (!this.live) return resolve(false)

      const wake = (finished) => {
        clearTimeout(timer)
        this.sleepers.delete(wake)
        resolve(finished)
      }
      const timer = setTimeout(() => wake(true), ms)
      this.sleepers.add(wake)
    })
  }

  #later(ms, run) {
    const timer = setTimeout(() => {
      this.timers.delete(timer)
      if (this.live) run()
    }, ms)
    this.timers.add(timer)
  }
}
