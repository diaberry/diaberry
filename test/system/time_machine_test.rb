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
    assert_equal "Lows", evaluate_script("document.activeElement.textContent.trim()")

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
    assert_current_path day_path(Date.new(2026, 7, 9))

    go_back
    assert_selector ".tm-month-days[data-month='2026-07']"
    back_to "2026"
    assert_year 2026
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
end
