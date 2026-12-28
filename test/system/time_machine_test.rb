require "application_system_test_case"

# The last section of Patterns, as a person uses it (SPEC §8.4.8).
class TimeMachineSystemTest < ApplicationSystemTestCase
  TODAY = Date.new(2026, 8, 19)

  setup do
    travel_to Time.utc(2026, 8, 19, 10)
    @user = create_user(timezone: "UTC", count_carbs: true)
    Current.user = @user
    already_on_a_phone
    sign_in_through_recovery
  end

  teardown do
    motion(nil)
    travel_back
  end

  # One total a day and no readings, which is all the section reads.
  def history_since(first)
    rows = (first..TODAY).map do |day|
      { day: day, readings_count: 288, pct_target: 55 + (day.month * 2) + (day.day % 5), pct_low: 2,
        bolus_units: 12, basal_units: 20, carbs_g: 150, range_low_mgdl: 70, range_high_mgdl: 180 }
    end
    DayStat.insert_all(rows)
  end

  def open_time_machine
    visit patterns_path
    watch_for_errors
    execute_script("document.querySelector('#time-machine').scrollIntoView()")
    assert_selector "#time-machine .tm-view"
  end

  def watch_for_errors
    execute_script("window.__errors = []; addEventListener('error', (e) => window.__errors.push(e.message))")
  end

  def assert_no_errors = assert_equal([], evaluate_script("window.__errors"))

  def middle = find(".tm-snail:not([hidden]) .tm-snail__big").text
  def period = find(".tm-snail:not([hidden]) .tm-snail__small").text

  def assert_year(year)
    assert_selector ".tm-year[data-year='#{year}'] .tm-year__title", text: year.to_s
    assert_selector ".tm-year", count: 1
  end

  # Both are links named for a screen reader, which Capybara does not go by.
  def open_month(name) = find("a.tm-month[aria-label^='Open #{name}']").click
  def back_to(year) = find("a[aria-label='Back to #{year}']").click

  def motion(setting)
    features = setting ? [ { name: "prefers-reduced-motion", value: setting } ] : []
    page.driver.browser.execute_cdp("Emulation.setEmulatedMedia", features: features)
  end

  # Where on the screen a month of the snail is: the middle of its arc, which the
  # middle of its box is not.
  def point_on(year, month)
    evaluate_script(<<~JS)
      (() => {
        const piece = document.querySelector(".tm-snail:not([hidden]) .tm-piece[data-year='#{year}'][data-month='#{month}']")
        const outer = piece.getPointAtLength(piece.getTotalLength() * 0.2)
        const towards = Math.hypot(220 - outer.x, 220 - outer.y)
        const inward = 14 / towards
        const at = new DOMPoint(outer.x + (220 - outer.x) * inward, outer.y + (220 - outer.y) * inward)
          .matrixTransform(piece.getScreenCTM())
        return [ Math.round(at.x), Math.round(at.y) ]
      })()
    JS
  end

  def pointer_to((x, y)) = page.driver.browser.action.move_to_location(x, y)

  # A phone's size, with the section on screen.
  def on_a_phone(size = PHONE)
    resize_to size
    visit patterns_path
    watch_for_errors
    find(".tm-tile").click
    assert_selector ".tm-screen:modal .tm-view"
    sliding_done ".tm-screen"
  end

  # Where the header stops and how tall it is when big: the year asked for
  # starts right under it.
  def scroll_under_header(selector, header:)
    execute_script(<<~JS)
      const stick = parseFloat(getComputedStyle(document.querySelector(".tm-view__picture")).top)
      document.querySelector(".tm-screen").scrollBy({ top: document.querySelector("#{selector}").getBoundingClientRect().top - document.querySelector(".tm-screen").getBoundingClientRect().top - stick - #{header}, behavior: "instant" })
    JS
  end

  # How far a year's title is from the bottom of the big header.
  def under_big_header(year)
    evaluate_script(<<~JS)
      document.querySelector(".tm-list__year[data-year='#{year}'] .tm-list__title").getBoundingClientRect().top -
        document.querySelector(".tm-head").getBoundingClientRect().bottom
    JS
  end

  def scrolled = evaluate_script("Math.round(document.querySelector('.tm-screen').scrollTop)")
  def sideways
    evaluate_script("Math.max(...[ document.documentElement, document.querySelector('.tm-screen') ].map((it) => it.scrollWidth)) - innerWidth")
  end
  def focused = evaluate_script("document.activeElement.getAttribute('aria-label')")
  def row(name) = find("a.tm-row[aria-label^='Open #{name}']")
  def assert_lit(year) = assert_selector(".tm-years__year.is-chosen[data-year='#{year}']")
  # Up, and done sliding up: a tap on the way lands on the day below.
  def assert_sheet(month)
    assert_selector "dialog.tm-days-dialog:modal .tm-month-days[data-month='#{month}']"
    sliding_done "dialog.tm-days-dialog"
  end
  def sliding_done(selector)
    page.document.synchronize do
      sliding = evaluate_script("document.querySelector('#{selector}').getAnimations().length")
      raise Capybara::ElementNotFound, "#{selector} is still sliding" unless sliding.zero?
    end
  end
  def assert_no_sheet = assert_no_selector("dialog.tm-days-dialog[open]", visible: :all)

  def window = find(".tm-view")["data-to"]
  # Waits, since a year still gliding into the row is not yet to be seen.
  def assert_held(*years)
    years.each { assert_selector ".tm-strip__year.is-held", text: it.to_s }
    assert_selector ".tm-strip__year.is-held", count: 3
  end
  def from = find(".tm-view")["data-from"]

  test "a year is chosen from its ring, its name on the snail or the row" do
    history_since Date.new(2019, 3, 10)
    open_time_machine

    assert_year 2026
    assert_equal "2026 so far", period

    pointer_to(point_on(2025, 5)).perform
    assert_selector ".tm-snail__small", text: "2025"
    assert_year 2026
    pointer_to([ 5, 5 ]).perform
    assert_selector ".tm-snail__small", text: "2026 so far"

    pointer_to(point_on(2025, 5)).click.perform
    assert_year 2025

    find(".tm-pill[data-year='2024']").click
    assert_year 2024
    assert_selector ".tm-pill.is-chosen[data-year='2024']"

    find("a[aria-label='Earlier years']").click
    assert_year 2023
    assert_selector ".tm-snail:not([hidden])[data-to='2023']"
    assert_selector ".tm-strip__year.is-chosen.is-held", text: "2023"

    assert_no_errors
  end

  # The design's year row: the three years move only as far as they must, one
  # at a time, and a drag looks further back without choosing anything.
  test "the year row moves the three years along and can be dragged" do
    history_since Date.new(2017, 3, 10)
    open_time_machine

    assert_held 2024, 2025, 2026
    assert_equal "2022", from
    assert_no_selector "a[aria-label='Later years']"

    find(".tm-strip__year", text: "2023").click
    assert_year 2023
    assert_held 2021, 2022, 2023
    assert_equal "2020", from

    find(".tm-strip__year", text: "2022").click
    assert_year 2022
    assert_equal "2023", window, "already among the three"

    find(".tm-strip__year", text: "2024").click
    assert_year 2024
    assert_held 2024, 2025, 2026

    row = find(".tm-strip__view")
    page.driver.browser.action.move_to(row.native).click_and_hold.move_by(120, 0).release.perform
    assert_selector ".tm-view[data-from='2020']"
    assert_year 2024
    assert_equal "2026", window

    find(".tm-strip__year", text: "2020").click
    assert_year 2020
    assert_held 2018, 2019, 2020

    find(".tm-tabs a", text: "Lows").click
    assert_selector ".tm--low"
    assert_held 2018, 2019, 2020
    assert_year 2020

    find("a[aria-label='Earlier years']").click
    assert_year 2017
    assert_held 2017, 2018, 2019
    assert_no_selector "a[aria-label='Earlier years']"

    find("a[aria-label='Later years']").click
    assert_year 2020

    assert_no_errors
  end

  test "a month opens onto its days and closes again, and focus follows it" do
    history_since Date.new(2025, 1, 1)
    open_time_machine

    open_month "March 2026"
    assert_selector ".tm-days a.tm-day", count: 31
    assert_selector ".tm-year", count: 0
    assert_selector ".tm-piece.is-lit", count: 1
    assert_equal "Mar 2026", period
    assert_equal "Back to 2026", evaluate_script("document.activeElement.getAttribute('aria-label')")

    month = middle
    find(".tm-day", exact_text: "14").hover
    assert_selector ".tm-snail__small", text: "14 Mar 2026"
    find(".tm-month-days__name").hover
    assert_selector ".tm-snail__small", exact_text: "Mar 2026"
    assert_equal month, middle

    send_keys :escape
    assert_year 2026
    assert_match "Open March 2026", evaluate_script("document.activeElement.getAttribute('aria-label')")

    open_month "March 2026"
    back_to "2026"
    assert_year 2026

    assert_no_errors
  end

  test "a tab keeps the year and the open month" do
    history_since Date.new(2024, 1, 1)
    open_time_machine

    find(".tm-pill[data-year='2025']").click
    open_month "May 2025"
    assert_selector ".tm-month-days"

    click_on "Lows"
    assert_selector ".tm-view.tm--low .tm-month-days[data-month='2025-05']"
    assert_equal "May 2025", period
    assert_selector ".tm-tabs a:focus", text: "Lows"

    back_to "2025"
    assert_year 2025
    click_on "Insulin"
    assert_selector ".tm-view.tm--insulin"
    assert_year 2025
  end

  test "a day opens its page, and Back comes back to the month" do
    history_since Date.new(2025, 1, 1)
    open_time_machine

    open_month "July 2026"
    find(".tm-day", exact_text: "9").click
    assert_current_path day_path(Date.new(2026, 7, 9)), ignore_query: true

    go_back
    assert_selector ".tm-month-days[data-month='2026-07']"
    back_to "2026"
    assert_year 2026
  end

  test "the day's own way back opens the tab and month it was found on" do
    history_since Date.new(2024, 1, 1)
    open_time_machine

    click_on "Lows"
    assert_selector ".tm-view.tm--low"
    find(".tm-pill[data-year='2025']").click
    open_month "May 2025"
    find(".tm-day", exact_text: "9").click
    assert_current_path day_path(Date.new(2025, 5, 9)), ignore_query: true

    # A step along, and it still knows the way.
    find(".period__step[title='The day after']").click
    assert_current_path day_path(Date.new(2025, 5, 10)), ignore_query: true
    watch_for_errors
    find("a[title='Back to Time machine']").click

    assert_selector ".tm-view.tm--low .tm-month-days[data-month='2025-05']"
    assert_equal "May 2025", period
    # On screen, as far up as the end of the page lets it come.
    box = evaluate_script("document.querySelector('#time-machine').getBoundingClientRect().toJSON()")
    assert_operator box["top"], :>=, -1
    assert_operator box["bottom"], :<=, evaluate_script("innerHeight")
    back_to "2025"
    assert_year 2025
    assert_no_errors
  end

  test "under three years the snail draws itself, once" do
    history_since TODAY - 200
    visit patterns_path
    execute_script("document.querySelector('#time-machine').scrollIntoView()")

    assert_selector ".tm-snail.is-drawing", visible: :all
    assert_no_selector ".tm-snail__ink[mask]", visible: :all

    click_on "Lows"
    assert_selector ".tm-view.tm--low"
    assert_no_selector ".tm-snail.is-drawing", visible: :all
    assert_no_selector ".tm-snail__ink[mask]", visible: :all
  end

  test "with less motion asked for, the snail is simply there" do
    motion "reduce"
    history_since TODAY - 200
    open_time_machine

    assert_no_selector ".tm-snail.is-drawing", visible: :all
    assert_no_selector ".tm-snail__ink[mask]", visible: :all
  end

  test "it fits a narrow computer window" do
    history_since Date.new(2017, 1, 1)

    [ [ 1280, 900 ], [ 1024, 800 ] ].each do |size|
      resize_to size
      open_time_machine
      open_month "March 2026"
      assert_selector ".tm-month-days"

      assert_operator evaluate_script("document.documentElement.scrollWidth - innerWidth"), :<=, 0, size.first.to_s
    end
  end

  test "the snail and its row of years stay inside a half-screen window" do
    history_since Date.new(2017, 1, 1)

    [ 880, 960, 1040 ].each do |width|
      resize_to [ width, 900 ]
      open_time_machine
      card, row, snail = evaluate_script(<<~JS)
        [ ".tm-sheet", ".tm-strip__arrow, .tm-strip__view", ".tm-snail" ].map((selector) => {
          const boxes = [ ...document.querySelectorAll(selector) ].map((it) => it.getBoundingClientRect()).filter((it) => it.width > 0)
          return { left: Math.min(...boxes.map((it) => it.left)), right: Math.max(...boxes.map((it) => it.right)) }
        })
      JS

      assert_operator row["left"], :>=, card["left"], "the row at #{width}"
      assert_operator row["right"], :<=, card["right"], "the row at #{width}"
      assert_operator snail["right"] - snail["left"], :>=, 270, "the snail at #{width}"
    end
  end

  test "a phone opens it from a box over the number boxes, and is left where it was" do
    history_since Date.new(2023, 1, 1)
    visit patterns_path
    assert_no_selector ".tm-tile"

    resize_to PHONE
    visit patterns_path
    watch_for_errors
    assert evaluate_script(<<~JS), "between the card and the number boxes"
      (() => {
        const box = (selector) => document.querySelector(selector).getBoundingClientRect()
        const tile = box(".tm-tile")
        return box(".layout .card").bottom <= tile.top && tile.bottom <= box(".layout > .rail").top
      })()
    JS
    assert_no_selector ".tm-screen"
    assert_selector ".tm-view", visible: :all

    execute_script("document.querySelector('.tm-tile').scrollIntoView({ block: 'center', behavior: 'instant' })")
    place = evaluate_script("Math.round(scrollY)")
    find(".tm-tile").click
    assert_selector ".tm-screen:modal .tm-view"
    assert_lit 2026

    # However far down, the way out is on the screen.
    scroll_under_header ".tm-list__year[data-year='2024'] .tm-list__title", header: 184
    assert_lit 2024
    find(".tm-top__close").click
    assert_no_selector ".tm-screen"
    assert_equal place, evaluate_script("Math.round(scrollY)")

    find(".tm-tile").click
    assert_selector ".tm-screen:modal .tm-view"
    send_keys :escape
    assert_no_selector ".tm-screen"

    find(".tm-tile").click
    assert_selector ".tm-screen:modal .tm-view"
    sliding_done ".tm-screen"
    page.driver.browser.action.move_to_location(195, 5).click.perform
    assert_no_selector ".tm-screen"
    assert_no_errors
  end

  test "it is there before anybody scrolls to it" do
    history_since Date.new(2025, 1, 1)
    visit patterns_path

    assert_selector "#time-machine .tm-view"
    assert_equal 0, evaluate_script("scrollY")
  end

  test "a phone's sheets slide away, and are simply gone with less motion asked for" do
    history_since Date.new(2025, 1, 1)
    on_a_phone
    going = ->(sheet, close) do
      evaluate_script("(() => { document.querySelector('#{close}').click(); " \
                      "return document.querySelector('#{sheet}').getAnimations().map((it) => it.animationName) })()")
    end

    row("July 2026").click
    assert_sheet "2026-07"
    assert_includes going.call(".tm-days-dialog", ".tm-month-days__close"), "tm-sink"
    assert_no_sheet
    assert_includes going.call(".tm-screen", ".tm-top__close"), "tm-sink"
    assert_no_selector ".tm-screen"

    motion("reduce")
    find(".tm-tile").click
    assert_selector ".tm-screen:modal"
    assert_empty going.call(".tm-screen", ".tm-top__close")
    assert_no_selector ".tm-screen", wait: 0
    assert_no_errors
  end

  test "a phone's screen is found as it was left, header and all" do
    history_since Date.new(2023, 1, 1)
    on_a_phone
    scroll_under_header ".tm-list__year[data-year='2024'] .tm-list__title", header: 184
    assert_lit 2024
    place = scrolled
    row("November 2024").click
    assert_sheet "2024-11"
    find(".tm-day", exact_text: "9").click
    find(".tm-open-day").click
    assert_selector ".day-bar"

    go_back
    assert_sheet "2024-11"
    find(".tm-month-days__close").click
    assert_no_sheet
    assert_selector ".tm-head.is-small"
    assert_lit 2024
    assert_in_delta place, scrolled, 4
    assert_no_errors
  end

  test "a phone's screen put away stays away when the page is come back to" do
    history_since Date.new(2025, 1, 1)
    on_a_phone
    find(".tm-top__close").click
    assert_no_selector ".tm-screen"

    visit diary_path
    go_back
    assert_selector ".tm-tile"
    assert_no_selector ".tm-screen"
  end

  test "on a phone the months are a list, under a header that shrinks" do
    history_since Date.new(2023, 3, 10)
    on_a_phone

    assert_selector ".tm-list__year", count: 4
    assert_equal %w[2026 2025 2024 2023], all(".tm-list__year").map { it["data-year"] }
    assert_match "August", first("a.tm-row").text
    assert_no_selector ".tm-year"
    assert_no_selector ".tm-head.is-small"
    assert_lit 2026

    scroll_under_header ".tm-list__year[data-year='2025'] .tm-list__title", header: 184
    assert_selector ".tm-head.is-small.is-tight"
    assert_lit 2025
    assert_equal "2025", find(".tm-head__when").text
    assert_equal 128, evaluate_script("Math.round(document.querySelector('.tm-head').getBoundingClientRect().top - document.querySelector('.tm-screen').getBoundingClientRect().top)")

    execute_script("document.querySelector('.tm-screen').scrollTo({ top: 0, behavior: 'instant' })")
    assert_no_selector ".tm-head.is-small"
    assert_lit 2026
    assert_no_errors
  end

  test "on a phone a chosen year is jumped to, with the big snail showing" do
    history_since Date.new(2019, 3, 10)
    on_a_phone

    find(".tm-years__year[data-year='2025']").click
    assert_lit 2025
    assert_no_selector ".tm-head.is-small"
    assert_in_delta 0, under_big_header(2025), 2

    find(".tm-years a[aria-label='Earlier years']").click
    assert_lit 2023
    assert_selector ".tm-years__year[data-year='2021'][tabindex='0']"
    assert_selector ".tm-snail:not([hidden])[data-to='2023']"
    assert_in_delta 0, under_big_header(2023), 2

    find(".tm-years a[aria-label='Later years']").click
    assert_lit 2026
    assert_no_selector ".tm-years a[aria-label='Later years']"
    assert_no_errors
  end

  test "on a phone a month is a sheet: one tap picks a day, the button opens it" do
    history_since Date.new(2025, 1, 1)
    on_a_phone

    row("July 2026").click
    assert_sheet "2026-07"
    assert_selector ".tm-open-day", exact_text: "Tap a day"
    assert_equal "Close", focused

    find(".tm-day", exact_text: "9").click
    assert_selector ".tm-day.is-picked", exact_text: "9"
    assert_selector ".tm-open-day:not([aria-disabled])", exact_text: "Open 9 July"
    assert_selector ".tm-month-days__sub", text: /9.*73% in range/
    assert_current_path patterns_path

    find(".tm-open-day").click
    assert_current_path day_path(Date.new(2026, 7, 9)), ignore_query: true

    go_back
    assert_sheet "2026-07"
    find(".tm-month-days__close").click
    assert_no_sheet
    assert_match "Open July 2026", focused

    row("July 2026").click
    assert_sheet "2026-07"
    assert_selector ".tm-open-day", exact_text: "Tap a day"
    send_keys :escape
    assert_no_sheet

    row("June 2026").click
    assert_sheet "2026-06"
    page.driver.browser.action.move_to_location(195, 20).click.perform
    assert_no_sheet
    assert_no_errors
  end

  test "on a phone the day's way back stands at the month it was found on" do
    history_since Date.new(2024, 1, 1)
    on_a_phone

    row("February 2025").click
    assert_sheet "2025-02"
    find(".tm-day", exact_text: "9").click
    find(".tm-open-day").click
    assert_current_path day_path(Date.new(2025, 2, 9)), ignore_query: true
    find("a[aria-label='Back to Time machine']", text: "Time machine").click

    assert_sheet "2025-02"
    find(".tm-month-days__close").click
    assert_no_sheet
    assert_lit 2025
    box = evaluate_script(%(document.querySelector(".tm-list a[data-month='2025-02']").getBoundingClientRect().toJSON()))
    assert_operator box["top"], :>=, evaluate_script("document.querySelector('.tm-head').getBoundingClientRect().bottom") - 1
    assert_operator box["bottom"], :<=, evaluate_script("innerHeight")
    assert_no_errors
  end

  test "a narrow phone says Back, and keeps the avatar on the screen" do
    history_since Date.new(2025, 1, 1)
    on_a_phone [ 390, 844 ]

    [ [ 390, "Time machine" ], [ 360, "Back" ], [ 320, "Back" ] ].each do |width, word|
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
                                      width: width, height: 780, deviceScaleFactor: 2, mobile: true)
      visit day_path(Date.new(2025, 9, 30), from: "time-machine", metric: "tir", month: "2025-09")

      assert_selector "a[aria-label='Back to Time machine']", exact_text: word
      assert_operator evaluate_script("document.querySelector('.avatar-button').getBoundingClientRect().right"), :<=, width
    end
  ensure
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "on a phone the sheet is reached and left with a keyboard" do
    history_since Date.new(2025, 1, 1)
    on_a_phone

    row("May 2026").send_keys :enter
    assert_sheet "2026-05"
    send_keys :escape
    assert_no_sheet
    assert_match "Open May 2026", focused
  end

  test "on a phone a tab keeps the place, the year and the small header" do
    history_since Date.new(2024, 1, 1)
    on_a_phone

    scroll_under_header ".tm-list__year[data-year='2025'] .tm-list__title", header: 184
    assert_selector ".tm-head.is-small"
    assert_lit 2025
    place = scrolled

    click_on "Lows"
    assert_selector ".tm-view.tm--low .tm-head.is-small"
    assert_lit 2025
    assert_in_delta place, scrolled, 4
    assert_no_errors
  end

  test "an open month follows the screen across the two layouts" do
    history_since Date.new(2025, 1, 1)
    on_a_phone

    row("April 2026").click
    assert_sheet "2026-04"

    resize_to DESKTOP
    assert_selector "dialog.tm-days-dialog[open]:not(:modal) .tm-month-days[data-month='2026-04']"
    assert_selector ".tm-year", count: 0

    resize_to PHONE
    assert_sheet "2026-04"
    assert_no_errors
  end

  test "nothing moves sideways on a phone or a tablet, with a month open or not" do
    history_since Date.new(2017, 1, 1)

    [ [ 360, 740 ], PHONE, TABLET ].each do |size|
      on_a_phone size
      assert_operator sideways, :<=, 0, size.first.to_s

      row("August 2026").click
      assert_sheet "2026-08"
      assert_operator sideways, :<=, 0, size.first.to_s
    end
  end

  test "a phone on its side keeps no header" do
    history_since Date.new(2024, 1, 1)
    on_a_phone PHONE_SIDEWAYS

    scroll_under_header ".tm-list__year[data-year='2025'] .tm-list__title", header: 0
    assert_no_selector ".tm-head.is-small"
    assert_operator evaluate_script("document.querySelector('.tm-head').getBoundingClientRect().bottom"), :<, 0

    # With no header to clear, a chosen year comes to the top, under the title.
    execute_script("document.querySelector('.tm-years').scrollIntoView({ behavior: 'instant', block: 'center' })")
    find(".tm-years__year[data-year='2025']").click
    assert_in_delta 0, evaluate_script(%(document.querySelector(".tm-list__year[data-year='2025'] .tm-list__title").getBoundingClientRect().top - document.querySelector(".tm-top").getBoundingClientRect().bottom)), 4
    assert_no_errors
  end

  test "on a phone a first day has a snail and no header" do
    history_since TODAY
    on_a_phone

    assert_selector ".tm-empty"
    assert_selector ".tm-snail"
    assert_no_selector ".tm-head, .tm-years"
    assert_no_errors
  end
end
