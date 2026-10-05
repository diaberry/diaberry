require "application_system_test_case"

# A finger swiped across the diary or a day steps it, by pressing the header's
# ‹ or › (SPEC §8.2, §8.3). The touches are Chrome's own input, so the browser
# decides what is a scroll and what is left to the page, as it does on a phone.
class SwipingAPageTest < ApplicationSystemTestCase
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
      Diaberry::SyntheticDay.new(date).readings.each do |reading|
        at = midnight + reading.minute.minutes
        next if at > Time.current
        rows << { measured_at: at, value_mgdl: (reading.mmol * Glucose::Units::MGDL_PER_MMOL).round,
                  source_uid: "s-#{date}-#{reading.minute}", day: date }
      end
    end
    GlucoseReading.import(rows)
    (0...count).each { DayStat.recompute(today - it, user: @user) }
  end

  # ---- the diary ----------------------------------------------------------

  test "swiping right on the diary shows the fortnight before, and left brings it back" do
    resize_to PHONE
    visit diary_path
    label = period_label

    swipe_across ".calendar-phone__grid", from: 0.2, to: 0.8
    assert_no_selector ".period__label", text: label
    assert_selector ".period__step[rel='next']"
    earlier = period_label

    swipe_across ".calendar-phone__grid", from: 0.8, to: 0.2
    assert_selector ".period__label", text: label
    assert_no_selector ".period__step[rel='next']"
    assert_not_equal label, earlier
  end

  test "the diary has nothing later than today, so a swipe left gives and comes back" do
    resize_to PHONE
    visit diary_path
    label = period_label

    swipe_across ".calendar-phone__grid", from: 0.8, to: 0.2
    nothing_steps

    assert_selector ".period__label", text: label
    assert_page_at_rest
  end

  test "a drag that begins and ends on one ring does not open its day" do
    resize_to PHONE
    visit diary_path
    label = period_label
    nothing_steps

    assert_selector ".day-dot", count: 14
    box = rect_of(all(".day-dot")[10])
    y = box[:y] + box[:height] / 2
    swipe from: [ box[:x] + 8, y ], to: [ box[:x] + 36, y ], pause: 0.03

    assert_selector ".period__label", text: label
    assert_current_path diary_path, ignore_query: true
    assert_page_at_rest
  end

  # An easy thumb swipe: about 70px, over about a third of a second. Neither far
  # enough to carry a page across nor quick enough to be a flick, and it steps.
  test "a relaxed swipe of a few centimetres steps the diary" do
    resize_to PHONE
    visit diary_path
    label = period_label

    swipe_across ".calendar-phone__grid", from: 0.2, to: 0.4, pause: 0.03

    assert_no_selector ".period__label", text: label
    assert_selector ".period__step[rel='next']"
  end

  test "so does a quick short flick" do
    resize_to PHONE
    visit diary_path
    label = period_label

    swipe_across ".calendar-phone__grid", from: 0.4, to: 0.52, tick: 0.005

    assert_no_selector ".period__label", text: label
  end

  test "the page only nudges with the finger, and never goes far" do
    resize_to PHONE
    visit diary_path
    box = rect_of(find(".calendar-phone__grid"))
    resting = body_state[:left]
    y = box[:y] + 40

    touch "touchStart", [ box[:x] + 40, y ]
    8.times { |step| touch "touchMove", [ box[:x] + 40 + 30 * (step + 1), y ] }
    sleep 0.1
    held = body_state[:left] - resting
    touch "touchEnd"

    assert_operator held, :>, 10, "it follows"
    assert_operator held, :<, 45, "but only a nudge, a finger 240px across moved it #{held.round}px"
  end

  test "a short slow drag lets go and the diary stays where it is" do
    resize_to PHONE
    visit diary_path
    label = period_label

    swipe_across ".calendar-phone__grid", from: 0.4, to: 0.48, pause: 0.03
    nothing_steps

    assert_selector ".period__label", text: label
    assert_page_at_rest
  end

  test "a drag that goes up and down scrolls and does not step" do
    resize_to PHONE
    visit diary_path
    label = period_label

    box = rect_of(find(".calendar-phone__grid"))
    swipe from: [ box[:x] + 200, box[:y] + 120 ], to: [ box[:x] + 150, box[:y] - 20 ]
    nothing_steps

    assert_selector ".period__label", text: label
  end

  test "a swipe from the screen's edge is left to the phone's Back" do
    resize_to PHONE
    visit diary_path
    label = period_label
    box = rect_of(find(".calendar-phone__grid"))

    swipe from: [ 8, box[:y] + 100 ], to: [ 300, box[:y] + 100 ]
    nothing_steps

    assert_selector ".period__label", text: label
  end

  test "a mouse dragged across the diary does not step it" do
    resize_to PHONE
    visit diary_path
    label = period_label
    # Pressed on a heading, not a ring: a mouse dragged off a link is the
    # browser's own drag-and-drop, which cancels the pointer before we see it.
    box = rect_of(find(".calendar-phone__head", match: :first))
    y = box[:y] + box[:height] / 2

    cdp "Input.dispatchMouseEvent", type: "mousePressed", x: 60, y: y, button: "left", buttons: 1, clickCount: 1
    cdp "Input.dispatchMouseEvent", type: "mouseMoved", x: 200, y: y, button: "left", buttons: 1
    cdp "Input.dispatchMouseEvent", type: "mouseMoved", x: 340, y: y, button: "left", buttons: 1
    cdp "Input.dispatchMouseEvent", type: "mouseReleased", x: 340, y: y, button: "left", clickCount: 1
    nothing_steps

    assert_selector ".period__label", text: label
  end

  test "a tablet steps the diary too" do
    resize_to TABLET
    visit diary_path
    label = period_label

    swipe_across ".calendar--desktop", from: 0.2, to: 0.8

    assert_no_selector ".period__label", text: label
    assert_selector ".period__step[rel='next']"
  end

  test "while the tagging pen is open a drag across the days is not a swipe" do
    resize_to TABLET
    visit diary_path
    label = period_label
    find(".pen-button").click
    assert_selector ".pen-button[aria-pressed='true']"

    swipe_across ".calendar--desktop", from: 0.2, to: 0.8
    nothing_steps

    assert_selector ".period__label", text: label
  end

  # ---- a day --------------------------------------------------------------

  test "swiping right on a day shows the day before, and left the day after" do
    resize_to PHONE
    date = Current.today - 5
    visit day_path(date)

    swipe_across ".day__head", from: 0.2, to: 0.8
    assert_current_path day_path(date - 1), ignore_query: true

    swipe_across ".day__head", from: 0.8, to: 0.2
    assert_current_path day_path(date), ignore_query: true
  end

  test "a day has nothing after today, so a swipe left gives and comes back" do
    resize_to PHONE
    visit day_path(Current.today)

    swipe_across ".day__head", from: 0.8, to: 0.2
    nothing_steps

    assert_current_path day_path(Current.today), ignore_query: true
    assert_page_at_rest
  end

  test "a finger on the day's chart reads it and does not step the day" do
    resize_to PHONE
    date = Current.today - 5
    visit day_path(date)

    swipe_across ".day-phone__stack", from: 0.2, to: 0.8
    nothing_steps

    assert_current_path day_path(date), ignore_query: true
  end

  # The wait for the next page is the server's and the road's, and what the
  # phone shows in it is the page that was being read, not a gap.
  test "while the next day loads, the day you were reading stays in place, dimmed" do
    resize_to PHONE
    date = Current.today - 5
    visit day_path(date)
    assert_selector ".day__head"
    resting = body_state
    page.execute_script(<<~JS)
      const fetched = window.fetch.bind(window)
      window.fetch = (...args) => new Promise((resolve) => setTimeout(() => resolve(fetched(...args)), 1500))
    JS

    swipe_across ".day__head", from: 0.2, to: 0.8
    sleep 0.8

    assert_current_path day_path(date), ignore_query: true
    waiting = body_state
    assert_in_delta resting[:left], waiting[:left], 1, "the page is back where it was"
    assert_in_delta 0.55, waiting[:opacity], 0.05, "and dimmed"

    assert_current_path day_path(date - 1), ignore_query: true, wait: 6
    assert_no_selector ".shell.is-swiping"
    assert_in_delta 1.0, body_state[:opacity], 0.001
  end

  test "a tablet steps the day, from beside the charts" do
    resize_to TABLET
    date = Current.today - 5
    visit day_path(date)

    swipe_across ".day__head", from: 0.2, to: 0.8

    assert_current_path day_path(date - 1), ignore_query: true
  end

  private

  # A step that should not happen has nowhere to show itself but later: the
  # label and the path are the same until the page has been asked for and drawn.
  def nothing_steps
    sleep 0.9
  end

  def period_label = find(".period__label").text

  # Nothing left moved or clipped once a page has come back.
  def assert_page_at_rest
    assert_no_selector ".shell.is-swiping"
    assert_equal [ "", "" ], page.evaluate_script(<<~JS)
      (() => { const body = document.querySelector(".layout > .card > .card__body"); return [ body.style.transform, body.style.opacity ] })()
    JS
  end

  def body_state
    page.evaluate_script(<<~JS).symbolize_keys
      (() => { const b = document.querySelector(".layout > .card > .card__body"); return { left: b.getBoundingClientRect().left, opacity: Number(getComputedStyle(b).opacity) } })()
    JS
  end

  def cdp(command, **params)
    page.driver.browser.execute_cdp(command, **params)
  end

  def rect_of(element)
    box = page.evaluate_script("(() => { const r = arguments[0].getBoundingClientRect(); return { x: r.left, y: r.top, width: r.width, height: r.height } })()", element)
    box.symbolize_keys
  end

  # Along the middle of an element, from one share of its width to another.
  def swipe_across(selector, from:, to:, pause: 0, tick: nil)
    box = rect_of(find(selector, match: :first))
    y = box[:y] + [ box[:height] / 2, 40 ].min
    swipe from: [ box[:x] + box[:width] * from, y ], to: [ box[:x] + box[:width] * to, y ],
          pause: pause, tick: tick
  end

  # `pause` is real time between touches, which is how a slow drag is made: it
  # stays slow however fast the machine is. `tick` is the opposite, for a flick.
  # A flick is judged on the speed of the finger, and a loaded runner takes tens
  # of milliseconds to deliver each touch, which made a quick swipe slow. So each
  # touch is stamped with the time it would have had, `tick` seconds after the
  # last, and the page reads that and not the clock.
  def swipe(from:, to:, steps: 10, pause: 0, tick: nil)
    began = Time.now.to_f
    touch "touchStart", from, at: tick && began
    steps.times do |step|
      share = (step + 1) / steps.to_f
      touch "touchMove", [ from[0] + (to[0] - from[0]) * share, from[1] + (to[1] - from[1]) * share ],
            at: tick && began + tick * (step + 1)
      sleep pause
    end
    touch "touchEnd", at: tick && began + tick * (steps + 1)
  end

  def touch(type, point = nil, at: nil)
    points = point ? [ { x: point[0], y: point[1] } ] : []
    params = { type: type, touchPoints: points }
    params[:timestamp] = at if at
    cdp "Input.dispatchTouchEvent", **params
  end
end
