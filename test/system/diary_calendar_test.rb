require "application_system_test_case"

class DiaryCalendarTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    Tag.seed_library!
    seed_days(40)
    already_on_a_phone
    sign_in_through_recovery
  end

  def seed_days(count)
    today = Current.today
    rows = []
    (0...count).each do |back|
      date = today - back
      midnight = date.in_time_zone("UTC").beginning_of_day
      generated = Diaberry::SyntheticDay.new(date)
      generated.readings.each do |reading|
        at = midnight + reading.minute.minutes
        next if at > Time.current
        rows << { measured_at: at, value_mgdl: (reading.mmol * Glucose::Units::MGDL_PER_MMOL).round,
                  source_uid: "s-#{date}-#{reading.minute}", day: date }
      end
    end
    GlucoseReading.import(rows)
    (0...count).each { DayStat.recompute(today - it, user: @user) }
    DayTag.create!(tag: Tag.find_by!(name: "Sick"), day: today - 2)
  end

  test "the desktop calendar shows a fortnight, and hovering a day raises its card" do
    resize_to DESKTOP
    visit diary_path

    assert_selector ".calendar--desktop .day-cell:not(.day-cell--filler)", count: 14
    assert_no_selector ".calendar-phone", visible: true

    cell = all(".calendar--desktop .day-cell:not(.day-cell--filler)").first
    cell.hover

    assert_selector ".day-tip__cta", text: "Click to zoom in"
  end

  test "clicking a day opens that day" do
    resize_to DESKTOP
    visit diary_path

    target = all(".calendar--desktop .day-cell:not(.day-cell--filler)").last
    label = target.find(".day-cell__date").text
    target.click

    assert_current_path %r{/days/\d{4}-\d{2}-\d{2}}
    assert_selector ".day__title"
    assert_selector "a.day__back[title='Back to your diary']"
    assert label.present?
  end

  test "the period control steps back and returns to today" do
    resize_to DESKTOP
    visit diary_path

    assert_selector ".period__label", text: "Last 2 weeks"

    find("a[rel=prev]").click

    assert_no_selector ".period__label", text: "Last 2 weeks"
    assert_selector "a", text: "Today"

    click_on "Today"

    assert_selector ".period__label", text: "Last 2 weeks"
  end

  test "the period dialog picks a month and saves it" do
    resize_to DESKTOP
    visit diary_path

    find(".period__label").click

    assert_selector "dialog[open] .dialog__head span", text: "Which period?"

    click_on "1 month"
    assert_selector ".dialog__preview", text: "Last month"

    within(".dialog__foot") { click_on "Save" }

    assert_selector ".period__label", text: "Last month"
    assert_selector ".calendar--desktop .day-cell:not(.day-cell--filler)", count: 30
  end

  test "the phone layout swaps the grid for rings and a detail card" do
    resize_to PHONE
    visit diary_path

    assert_selector ".calendar-phone .day-dot", minimum: 14
    assert_no_selector ".calendar--desktop", visible: true
    assert_selector ".day-detail"

    all(".calendar-phone .day-dot").first.click

    assert_selector ".day-detail a", text: "Open this day"
  end

  # The phone's arrival (SPEC §8.2 item 5). What a test can hold still is which
  # animation each piece is *given*: it is read off the computed style, which
  # keeps its name after the animation has finished, where `getAnimations()`
  # would be empty by the time the page had loaded.
  # The newest day is chosen when none is asked for, so a chosen ring is on the
  # page before anything is tapped and waiting for one would read the page that
  # is being left. The first ring is the oldest day, which is not that one: the
  # tap has landed when *it* is the chosen ring.
  def tap_first_ring
    ring = all(".calendar-phone .day-dot").first
    id = ring[:id]
    ring.click
    assert_selector "##{id}[aria-current=true]"
  end

  def arrival
    page.evaluate_script(<<~JS)
      (() => {
        const grid = document.querySelector(".calendar-phone")
        const name = (selector) => {
          const el = document.querySelector(selector)
          return el && getComputedStyle(el).animationName
        }
        return {
          arriving: grid.classList.contains("is-arriving"),
          // A ring that is not the chosen one: that one has the settle as well.
          dot: name(".calendar-phone .day-dot[aria-current='false']"),
          ring: name(".calendar-phone .day-dot[aria-current='false'] .day-dot__ring [class*='ring--']"),
          card: name(".calendar-phone .day-detail")
        }
      })()
    JS
  end

  test "the phone grid arrives with a ripple, each ring drawing its arc, and the card last" do
    resize_to PHONE
    visit diary_path

    assert_equal({ "arriving" => true, "dot" => "om-rise", "ring" => "ring-draw", "card" => "om-rise" }, arrival)
  end

  test "a ring is drawn from nothing up to its share of the day" do
    resize_to PHONE
    visit diary_path
    assert_selector ".calendar-phone .ring--target"

    # Played again and stopped part of the way, since a real one is over before
    # the page has finished loading.
    drawn = page.evaluate_script(<<~JS)
      (() => {
        const grid = document.querySelector(".calendar-phone")
        grid.classList.remove("is-arriving"); void grid.offsetWidth; grid.classList.add("is-arriving")
        const ring = document.querySelector(".calendar-phone .ring--target")
        const animation = ring.getAnimations().find((a) => a.animationName === "ring-draw")
        animation.pause()
        animation.currentTime = animation.effect.getComputedTiming().delay + 150
        return [ parseFloat(getComputedStyle(ring).strokeDasharray),
                 parseFloat(ring.getAttribute("stroke-dasharray")) ]
      })()
    JS

    partway, whole = drawn
    assert_operator whole, :>, 0
    assert_operator partway, :>, 0
    assert_operator partway, :<, whole, "the arc is on its way, not drawn already: #{drawn}"
  end

  # Every tap on a ring is a whole-page visit to the Diary with that day chosen,
  # and a CSS animation plays for everything a new page draws. Without
  # `diary-arrive` the grid would ripple and redraw under every finger.
  test "tapping a ring does not play the arrival again" do
    resize_to PHONE
    visit diary_path
    assert arrival["arriving"]

    tap_first_ring

    assert_equal({ "arriving" => false, "dot" => "none", "ring" => "none", "card" => "none" }, arrival)
  end

  test "stepping to another window does not play it either" do
    resize_to PHONE
    visit diary_path
    assert arrival["arriving"]

    window = find(".period__label").text
    find("a[rel=prev]").click

    assert_no_selector ".period__label", text: window
    assert_selector ".calendar-phone .day-dot", minimum: 7
    assert_equal false, arrival["arriving"]
  end

  test "coming back to the Diary plays it, from a day's own arrow and from Back" do
    resize_to PHONE
    visit diary_path
    tap_first_ring
    assert_equal false, arrival["arriving"]

    click_on "Open this day"
    assert_selector ".day-bar__pill", text: "Diary"
    find(".day-bar__pill", text: "Diary").click

    assert_selector ".calendar-phone"
    assert_equal({ "arriving" => true, "dot" => "om-rise", "ring" => "ring-draw", "card" => "om-rise" }, arrival)

    # And the way an iPhone does it: the edge swipe, which is the browser's Back
    # and hands Turbo the page it stored when it was last here.
    tap_first_ring
    click_on "Open this day"
    assert_selector ".day-bar__pill", text: "Diary"
    page.go_back

    assert_selector ".calendar-phone"
    assert_equal true, arrival["arriving"]
  end

  # Turbo stores a snapshot of the page it is leaving, to show at once if the
  # person comes back. Stored with the class, a tap on a ring whose page was
  # visited before would show that snapshot and play the arrival on it.
  test "the page Turbo keeps for Back is stored without the arrival" do
    resize_to PHONE
    visit diary_path
    assert arrival["arriving"]

    page.execute_script("document.dispatchEvent(new Event('turbo:before-cache'))")

    assert_equal false, arrival["arriving"]
  end

  # The way back from a day is the one thing that chooses a day for the Diary.
  # A tab carries the period and never a day, so leaving the Diary by one and
  # coming back starts from the newest day again: a day opened from a month ago
  # does not follow the person around.
  test "coming back from a day by its arrow chooses that day, and a tab starts again from the newest" do
    resize_to PHONE
    visit diary_path
    newest = find(".day-dot[aria-current=true]")[:id]

    ring = all(".calendar-phone .day-dot").first
    id = ring[:id]
    refute_equal newest, id
    ring.click
    assert_selector "##{id}[aria-current=true]"
    title = find(".day-detail__head span").text

    click_on "Open this day"
    assert_selector ".day-bar__pill", text: "Diary"
    find(".day-bar__pill", text: "Diary").click

    assert_selector "##{id}[aria-current=true]"
    assert_selector ".day-detail__head span", text: title
    assert_selector ".day-dot[aria-current=true]", count: 1
    # and it says so: the ring settles from a stronger green once the grid is in
    settle = page.evaluate_script(
      "getComputedStyle(document.querySelector('.day-dot[aria-current=true]')).animationName")
    assert_includes settle, "day-dot-settle"

    # Another tab and back by the Diary tab: no day is carried, the newest again.
    click_on "Appointments"
    assert_selector ".tabs [aria-current=page]", text: "Appointments"
    click_on "Diary"
    assert_selector ".calendar-phone"
    assert_selector "##{newest}[aria-current=true]"
    assert_no_selector "##{id}[aria-current=true]"
  end

  # Turbo draws the page it has stored for an address at once, and the real one
  # when it arrives, so the second replaces the first. The arrival the first had
  # begun must neither be cut off (the class taken away, the rings snapping to
  # their ends) nor start over: the second carries on from where it had got to.
  test "a page Turbo draws from its cache keeps playing when the real one replaces it" do
    resize_to PHONE
    visit diary_path
    tap_first_ring
    click_on "Open this day"
    assert_selector ".day-bar__pill", text: "Diary"

    # The tapped ring's page is the one the arrow asks for, and Turbo has it.
    page.execute_script(<<~JS)
      window.__seen = {}
      document.addEventListener("turbo:render", () => {
        const preview = document.documentElement.hasAttribute("data-turbo-preview")
        if (preview) return window.__seen.previewAt = performance.now()

        window.__seen.freshAt = performance.now()
        window.__seen.times = document.querySelector(".calendar-phone")
          .getAnimations({ subtree: true }).map((a) => a.currentTime)
        document.documentElement.dataset.freshDrawn = "yes"
      })
    JS
    find(".day-bar__pill", text: "Diary").click
    # The stored page is on screen first and satisfies any wait for the grid, so
    # the wait is for the real one to have been drawn.
    assert_selector "html[data-fresh-drawn=yes]"

    seen = page.evaluate_script("window.__seen")
    assert seen["previewAt"], "Turbo drew the page it had stored first"
    assert seen["freshAt"], "and the real one after it"
    assert_equal true, arrival["arriving"], "the real one kept the arrival"
    assert_not_empty seen["times"], "and its animations are running"
    # How far along they are is read against how long the stored page was on
    # screen. The two are measured at different moments (a render event is not
    # the instant the controller connected), so a few milliseconds either way is
    # noise on a slow machine; an animation that had started over reads about 0.
    # An answer inside a few milliseconds cannot tell the two apart, and the
    # class above has still said it kept the arrival.
    gap = seen["freshAt"] - seen["previewAt"]
    assert_operator seen["times"].min, :>, gap / 2, "carried on from the stored page's, not from nothing" if gap > 4
  end

  # A tap chooses a ring in place and nothing settles: it is the person's own
  # press, not the Diary showing where they were.
  test "a tapped ring does not settle" do
    resize_to PHONE
    visit diary_path
    tap_first_ring

    settle = page.evaluate_script(
      "getComputedStyle(document.querySelector('.day-dot[aria-current=true]')).animationName")
    assert_equal "none", settle
  end

  # The diary refreshes itself every minute by morphing the page in place. The
  # server's HTML says `is-arriving`; a grid that had been told to keep still
  # must not be handed it back, or the minute's refresh would play the arrival.
  test "the minute's refresh does not play it on a grid that was told to keep still" do
    resize_to PHONE
    visit diary_path
    tap_first_ring
    assert_equal false, arrival["arriving"]

    page.execute_script(<<~JS)
      document.addEventListener("turbo:morph", () => document.documentElement.dataset.morphed = "yes", { once: true })
      Turbo.session.refresh(location.href)
    JS
    assert_selector "html[data-morphed=yes]"

    assert_equal false, arrival["arriving"]
  end

  test "a tagged day is marked on both layouts" do
    resize_to DESKTOP
    visit diary_path
    assert_selector ".day-cell__tags .tag-chip", text: "Sick"

    resize_to PHONE
    visit diary_path
    assert_selector ".day-dot--tagged"
  end

  test "the rail opens into the five-band breakdown" do
    resize_to DESKTOP
    visit diary_path

    assert_selector ".rail-tile--tir .rail-tile__big b"

    find(".rail-tile--tir").click

    assert_selector ".tir-row", count: 5
    assert_selector ".meta", text: /mmol\/L · target/
    # The face that folded away is gone from the tab order too, not just faded.
    assert_no_selector ".rail-tile__big"
    assert_selector ".rail-tile__toggle[aria-expanded=true]"

    find(".rail-tile--tir").click

    assert_selector ".rail-tile__big"
    assert_no_selector ".tir-row"
  end
  # The face leaving goes before the face arriving paints. Both at half opacity
  # read as double vision rather than as a fade: a big 76% ghosted across the
  # five bands that say the same thing.
  test "the two faces of the tile are never on screen together" do
    resize_to DESKTOP
    visit diary_path
    assert_selector ".rail-tile--tir .rail-tile__big b"

    find(".rail-tile--tir").click

    timings = page.evaluate_script(<<~JS)
      (() => {
        const ms = v => parseFloat(v) * (v.trim().endsWith("ms") ? 1 : 1000)
        const leaving = document.querySelector(".rail-tile__panels > .is-leaving")
        const arriving = document.querySelector(
          ".rail-tile__panels > .rail-tile__body:not(.is-leaving)")
        if (!leaving || !arriving) return null

        const out = getComputedStyle(leaving), into = getComputedStyle(arriving)
        return [ ms(out.animationDelay) + ms(out.animationDuration), ms(into.animationDelay) ]
      })()
    JS

    assert_not_nil timings, "the fold was over before this could be read"
    gone, arrives = timings
    assert_operator arrives, :>=, gone,
                    "the face arriving starts painting before the one leaving has gone"
  end

  # Nothing in the rail animates on arrival. Animating the collapsed tile left
  # one card fading in on every load while the rest of the rail did not, which
  # read as a bug.
  test "the rail does not animate on load" do
    visit diary_path
    assert_selector ".rail-tile--tir"

    animations = page.evaluate_script(<<~JS)
      (() => {
        const name = s => getComputedStyle(document.querySelector(s)).animationName
        return { body: name('.rail-tile--tir .rail-tile__body--collapsed'),
                 tir: name('.rail-tile--tir .bar-svg'),
                 insulin: name('.rail-tile--insulin .bar-svg'),
                 cell: name('.day-cell .bar-svg') }
      })()
    JS

    assert_equal({ "body" => "none", "tir" => "none", "insulin" => "none", "cell" => "none" },
                 animations)
  end

  # The design renders inside a fixed 857px frame, which stretches its rows
  # about 22% past the 132px minimum in its own CSS: 162px at this width, and
  # the same at every window height. Tying ours to the viewport instead gave
  # anything from 132 to 200, so the rendered heights are the minimum here.
  test "a calendar row is as tall as the design's, whatever the window" do
    row_height = -> do
      visit diary_path
      assert_selector ".day-cell"
      page.evaluate_script(
        "Math.round(document.querySelector('.calendar--desktop .day-cell')" \
        ".getBoundingClientRect().height)")
    end

    resize_to DESKTOP
    assert_in_delta 162, row_height.call, 1

    page.driver.browser.manage.window.resize_to(1440, 780)
    assert_in_delta 162, row_height.call, 1

    page.driver.browser.manage.window.resize_to(1100, 900)
    assert_in_delta 144, row_height.call, 1
  end

  test "the avatar carries no underline" do
    visit diary_path

    assert_equal "none", page.evaluate_script(
      "getComputedStyle(document.querySelector('.avatar-button')).textDecorationLine")
  end
  # The vendored font was reaching the browser as a 404: tokens/fonts.css asked
  # for "figtree-latin.woff2", Propshaft resolved that against the stylesheet's
  # own directory, found nothing, and left the url() alone — so every screen
  # rendered in the fallback stack.
  test "the app renders in the font it ships" do
    visit diary_path
    assert_selector ".rail"

    assert page.evaluate_script("document.fonts.check('400 15px Figtree')"),
           "Figtree should be loaded, not silently fallen back on"
  end

  test "the mark goes home, at the period the diary opens with" do
    visit diary_path(length: 30)

    find(".app-header__mark").click

    assert_current_path "/"
    assert_selector ".period__label", text: "Last 2 weeks"
  end

  # UX 101, and the reason it did not work: .dialog__wrap covers the viewport
  # inside the <dialog>, so the old test for a click on the dialog element
  # itself never matched.
  test "clicking away from the period dialog closes it, and clears the URL" do
    visit diary_path
    find(".period__label").click
    assert_selector "dialog[open] .mini-calendar"

    find(".dialog__wrap").click(x: -450, y: -300)

    assert_no_selector "dialog[open]"
    assert_no_match(/period=1/, current_url)
  end

  # The design tints the days a pick would cover, so you can see what "1 July"
  # would mean before committing to it.
  test "hovering a day in the dialog previews the window it would pick" do
    visit diary_path(period: 1, cal: last_month)
    assert_selector ".mini-calendar a"

    preview_from(4, 14)

    find(".dialog__head span").hover
    assert_no_selector ".mini-calendar .is-preview"
  end

  test "a longer window previews more days" do
    visit diary_path(length: 30, period: 1, cal: last_month)
    assert_selector ".mini-calendar a"

    preview_from(2, 30)
  end

  # Days after today cannot start a window and preview nothing, so the month on
  # show is last month: early in this one there are no days to point at.
  def last_month
    (Current.today.beginning_of_month - 1).strftime("%Y-%m")
  end

  # The tint stops at the edge of the month on show, as the design's does:
  # there are no cells past it to colour.
  def preview_from(index, span)
    days = all(".mini-calendar a, .mini-calendar button[disabled]")
    days[index].hover
    assert_selector ".mini-calendar .is-preview", count: [ span, days.length - index ].min
  end

  # The + was drawn twice, by the wrapper and by the button inside it.
  test "the + on a tagged day is a single dashed box" do
    date = Current.today - 2
    visit diary_path

    find("#day-cell-#{date.iso8601}").hover
    boxes = page.evaluate_script(<<~JS)
      (() => {
        const wrap = document.querySelector('.day-cell__tag-add')
        const button = wrap.querySelector('.day-cell__tag-button')
        const size = e => { const b = e.getBoundingClientRect(); return [ Math.round(b.width), Math.round(b.height) ] }
        return { wrapBorder: getComputedStyle(wrap).borderStyle, wrap: size(wrap),
                 buttonBorder: getComputedStyle(button).borderStyle, button: size(button) }
      })()
    JS

    assert_equal "none", boxes["wrapBorder"]
    assert_equal "dashed", boxes["buttonBorder"]
    assert_equal boxes["button"], boxes["wrap"], "the wrapper should hug the button"
  end
  # A 90 day calendar is two and a half screens tall. The rail used to stretch
  # to all of it, which left six tiles with a couple of hundred pixels of
  # nothing inside each. It fills the column up to one screenful now and sticks
  # there while the calendar scrolls past.
  test "a long period does not stretch the rail past a screenful" do
    visit diary_path(length: 90)
    assert_selector ".rail-tile--tir"

    sizes = page.evaluate_script(<<~JS)
      (() => {
        const h = s => Math.round(document.querySelector(s).getBoundingClientRect().height)
        return { card: h('.card'), rail: h('.rail'), screen: window.innerHeight }
      })()
    JS

    assert_operator sizes["card"], :>, sizes["screen"], "the calendar should be the long one"
    assert_operator sizes["rail"], :<=, sizes["screen"]

    page.execute_script("window.scrollTo(0, 900)")
    assert_equal 16, page.evaluate_script(
      "Math.round(document.querySelector('.rail').getBoundingClientRect().top)")
  end

  # Two columns that end together, and end in the same place wherever you are:
  # a short page grows to a screenful rather than leaving the rail hanging, and
  # a long one lets the rail stop there. Nothing jumps as you change tab or
  # period.
  test "the rail ends in the same place on every screen and every period" do
    paths = [ diary_path, diary_path(length: 90), patterns_path,
              appointment_desk_path, reports_path ]

    boxes = paths.map do |path|
      visit path
      assert_selector ".rail-tile--tir"
      page.evaluate_script(<<~JS)
        (() => {
          const b = s => { const r = document.querySelector(s).getBoundingClientRect()
            return { top: Math.round(r.top), bottom: Math.round(r.bottom) } }
          return { card: b(".card"), rail: b(".rail"), screen: window.innerHeight }
        })()
      JS
    end

    rails = boxes.map { [ it["rail"]["top"], it["rail"]["bottom"] ] }
    assert_equal 1, rails.uniq.length, "the rail moved between screens: #{rails.inspect}"

    boxes.each_with_index do |box, index|
      # and where the page is short, the card comes down to meet it
      next if box["card"]["bottom"] > box["screen"]
      assert_equal box["card"]["bottom"], box["rail"]["bottom"], paths[index]
    end
  end

  # The other half of "two columns that end together": the rail was capped at a
  # screenful to stop it hanging below a long card. On a phone it is under the
  # card, and on a small one its own tiles are taller than that cap — they
  # spilled out of the bottom of it and the footer mark landed on them.
  test "on a small phone the rail is as tall as the tiles in it" do
    resize_to [ 390, 620 ]
    visit diary_path
    assert_selector ".rail-tile--tir"

    box = page.evaluate_script(<<~JS)
      (() => {
        const rail = document.querySelector('.rail').getBoundingClientRect()
        const tiles = [ ...document.querySelectorAll('.rail > *') ]
        const last = tiles[tiles.length - 1].getBoundingClientRect()
        const mark = document.querySelector('.footer-mark').getBoundingClientRect()
        return { railBottom: rail.bottom, tileBottom: last.bottom, markTop: mark.top }
      })()
    JS

    assert_operator box["railBottom"], :>=, box["tileBottom"] - 1,
                    "the rail should be as tall as the tiles inside it"
    assert_operator box["markTop"], :>=, box["tileBottom"] - 1,
                    "the footer mark should sit below the last tile, not on it"
  end

  # The mark is hidden on a phone, and its link has to go with it: leaving the
  # link in a two-column grid kept a third item and pushed the avatar down.
  test "on a phone the avatar sits on the same row as the period control" do
    resize_to PHONE
    visit diary_path

    tops = page.evaluate_script(<<~JS)
      (() => {
        const top = s => Math.round(document.querySelector(s).getBoundingClientRect().top)
        return { pill: top('.period'), avatar: top('.avatar-button') }
      })()
    JS

    assert_in_delta tops["pill"], tops["avatar"], 4
    assert_no_selector ".app-header__mark", visible: true
  end
end
