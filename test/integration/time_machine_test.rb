require "test_helper"

class TimeMachineTest < ActionDispatch::IntegrationTest
  FRAME = { "Turbo-Frame" => "time-machine" }.freeze
  NOW = Time.utc(2026, 8, 19, 10)
  TODAY = Date.new(2026, 8, 19)

  setup do
    travel_to NOW
    @user = create_user_with_passkey(timezone: "Europe/Oslo", count_carbs: true)
    Current.user = @user
    sign_in_with_passkey
  end

  teardown { travel_back }

  def day(date, target: 70.0, low: 2.0, bolus: 12.0, basal: 20.0, carbs: 150.0, readings: 288)
    DayStat.create!(day: date, readings_count: readings, pct_target: target, pct_low: low,
                    bolus_units: bolus, basal_units: basal, carbs_g: carbs,
                    range_low_mgdl: 70.0, range_high_mgdl: 180.0)
  end

  def two_years
    (Date.new(2025, 3, 1)..TODAY).step(7).each { day it }
  end

  def frame(headers: {}, **params)
    get time_machine_path(**params), headers: FRAME.merge(headers)
    response
  end

  def etag(**params) = frame(**params).headers["ETag"]
  def unchanged?(tag, **params) = frame(headers: { "HTTP_IF_NONE_MATCH" => tag }, **params).status == 304

  def queries
    seen = []
    subscriber = ->(*, payload) { seen << payload[:sql] unless payload[:name] == "SCHEMA" || payload[:cached] }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") { yield }
    seen
  end

  def tabs = css_select(".tm-tabs a").map { it.text.strip }

  test "Patterns holds an empty frame for it, fetched when it is scrolled to" do
    two_years

    seen = queries { get patterns_path(length: 90) }

    assert_select "section#time-machine[data-print=hide] turbo-frame#time-machine[loading=lazy][src=?]",
                  "/patterns/time_machine"
    assert_select "section#time-machine .section-rule span", text: "Time machine"
    assert_select "turbo-frame#patterns #time-machine", 0
    assert_empty seen.grep(/strftime/), "Patterns ran the Time machine's query"
  end

  test "it is there when the period has no readings at all" do
    day Date.new(2025, 1, 1)

    get patterns_path

    assert_select ".empty-panel"
    assert_select "turbo-frame#time-machine"
  end

  test "asked for outright, it is Patterns that opens, at the section" do
    get time_machine_path

    assert_redirected_to "/patterns#time-machine"
  end

  test "signed out it answers nothing" do
    reset!

    get time_machine_path, headers: FRAME

    assert_response :redirect
    assert_not_includes response.body, "tm-view"
  end

  test "this year is shown month by month, with the newest year in colour" do
    two_years

    frame

    assert_response :success
    assert_select ".tm-view.tm--tir"
    assert_equal [ "In range", "Lows", "Insulin", "Carbs" ], tabs
    assert_select ".tm-year:not([hidden])[data-year='2026'] .tm-month:not(.tm-month--blank)", 8
    assert_select ".tm-year:not([hidden]) .tm-month--blank", 4
    assert_select ".tm-year[hidden][data-year='2025'] .tm-month:not(.tm-month--blank)", 10
    assert_select ".tm-month__value", text: "70%"
    assert_select ".tm-piece.is-lit[data-year='2026']"
    assert_select ".tm-piece.is-lit[data-year='2025']", 0
    assert_select ".tm-snail__big", text: "70%"
    assert_select ".tm-snail__small", text: "2026 so far"
    assert_select ".tm-snail g[role=img][aria-label=?]",
                  "In range month by month, drawn as a snail with one turn per year. 2026: 70%."
    assert_select ".tm-key", text: /Less\s+More time in range/
    assert_select ".tm-strip", 0
  end

  test "a history of a year or less is all in colour" do
    (TODAY - 200..TODAY).step(7).each { day it }

    frame

    assert_select ".tm-piece:not(.is-lit)", 0
  end

  test "another year can be asked for, and its number stands in the middle" do
    two_years

    frame(year: 2025)

    assert_select ".tm-year:not([hidden])[data-year='2025']"
    assert_select ".tm-snail__small", text: "2025"
    assert_select ".tm-piece.is-lit[data-year='2025']"
    assert_select ".tm-pill.is-chosen[data-year='2025']"
  end

  test "each tab is its own drawing of the same years" do
    two_years

    frame(metric: "low")
    assert_select ".tm--low .tm-month__value", text: "2.0%"
    assert_select ".tm-key", text: /More time low/

    frame(metric: "insulin")
    assert_select ".tm--insulin .tm-month__value", text: "32 U"
    assert_select ".tm-snail__small", text: "a day, 2026 so far"

    frame(metric: "carbs")
    assert_select ".tm--carbs .tm-month__value", text: "150 g"
  end

  test "the carbs tab follows the switch, and insulin needs a day of it" do
    day TODAY - 3, bolus: 0.0, basal: 0.0

    frame
    assert_equal [ "In range", "Lows", "Carbs" ], tabs

    @user.update!(count_carbs: false)
    frame(metric: "carbs")
    assert_equal [ "In range", "Lows" ], tabs
    assert_select ".tm-view.tm--tir"
  end

  test "a tab, year or month that makes no sense is answered calmly" do
    two_years

    [ { metric: "average" }, { year: "1800" }, { year: "next" }, { metric: [ "low" ] }, { year: { a: 1 } } ].each do |params|
      frame(**params)

      assert_response :success, params.inspect
      assert_select ".tm-view.tm--tir", 1, params.inspect
      assert_select ".tm-year:not([hidden])[data-year='2026']", 1, params.inspect
    end
  end

  test "nothing at the top of Patterns reaches it" do
    two_years
    tag = Tag.create!(name: "Sick")
    DayTag.create!(tag: tag, day: TODAY - 7)

    plain = frame.body
    narrowed = frame(length: 90, start: "2025-06-01", hide: [ tag.id ], dows: [ 1 ]).body

    assert_equal plain, narrowed
  end

  test "months with little or nothing to go on say so" do
    (1..3).each { day Date.new(2026, 5, it) }
    (10..31).each { day Date.new(2026, 7, it) }

    frame

    may, june, july, august = css_select(".tm-year:not([hidden]) .tm-month:not(.tm-month--blank)")
    assert_match(/May\s*May\s*3 days\s*70%/, may.text.squish)
    assert_match(/June\s*Jun\s*No data/, june.text.squish)
    assert_match(/July\s*Jul\s*70%/, july.text.squish)
    assert_match(/August\s*Aug\s*No data/, august.text.squish)
    assert_includes june["class"], "tm-month--none"
    assert_select ".tm-piece.tm-piece--gap[data-month='6']"
  end

  test "the first month says where it began and this one that it is still going" do
    (Date.new(2026, 7, 6)..TODAY).each { day it }

    frame

    assert_select ".tm-month__note", text: "from 6 Jul"
    assert_select ".tm-month__note", text: "so far"
  end

  test "a long history has a strip of every year, and arrows that stop at the ends" do
    (2017..2026).each { day Date.new(it, 4, 1) }

    frame

    assert_select ".tm-strip__year", 10
    assert_select ".tm-snail", 4
    assert_select ".tm-snail:not([hidden])[data-years='2024 2025 2026']"
    assert_select ".tm-strip__arrow--older:not([hidden])[href*='year=2023']"
    assert_select ".tm-strip__arrow--newer:not([hidden])", 0

    frame(year: 2017)

    assert_select ".tm-snail:not([hidden])[data-years='2017 2018 2019']"
    assert_select ".tm-snail:not([hidden]) .tm-snail__mark", 0
    assert_select ".tm-strip__arrow--older:not([hidden])", 0
    assert_select ".tm-strip__arrow--newer:not([hidden])[href*='year=2020']"
  end

  test "a year with nothing in it can still be chosen" do
    day Date.new(2023, 4, 1)
    day Date.new(2025, 4, 1)

    frame(year: 2024)

    assert_select ".tm-snail__big", text: "No data"
    assert_select ".tm-year:not([hidden]) .tm-month--none", 12
  end

  test "somebody who lives south of the equator has summer on the left" do
    @user.update!(timezone: "Australia/Sydney")
    day TODAY - 3

    frame

    assert_equal %w[Summer Autumn Winter Spring], season_names_from_the_left
  end

  def season_names_from_the_left
    css_select(".tm-snail:not([hidden]) .tm-snail__seasons text").map { it.text.strip }
  end

  test "a trip leaves the seasons where home puts them, and a new home moves them" do
    day TODAY - 3
    ZonePeriod.create!(kind: "trip", zone: "Australia/Sydney", city: "Sydney",
                       starts_at: 5.days.ago, ends_at: 2.days.from_now)

    frame
    assert_equal %w[Winter Spring Summer Autumn], season_names_from_the_left
    held = response.headers["ETag"]

    ZonePeriod.where(kind: "trip").delete_all
    @user.update!(timezone: "Australia/Sydney")

    assert_not unchanged?(held)
    assert_equal %w[Summer Autumn Winter Spring], season_names_from_the_left
  end

  test "day one is a dotted snail and a word about waiting, with no tabs or key" do
    frame

    assert_select ".tm-snail__big", text: "Day 1"
    assert_select ".tm-snail__small", text: "you start here"
    assert_select ".tm-snail__track"
    assert_select ".tm-empty__title", text: "Not much to see yet"
    assert_select ".tm-empty__body", text: /carry on as usual/
    assert_select ".tm-tabs, .tm-key, .tm-year, .tm-strip", 0

    day TODAY
    frame
    assert_select ".tm-snail__big", text: "Day 1"
  end

  test "an unchanged history costs a 304, and any change to it does not" do
    two_years
    held = etag
    assert unchanged?(held)

    DayStat.find_by!(day: Date.new(2025, 3, 1)).update!(pct_target: 50.0, updated_at: 1.hour.from_now)
    assert_not unchanged?(held), "after a sync"

    held = etag
    DayStat.find_by!(day: Date.new(2025, 3, 8)).destroy!
    assert_not unchanged?(held), "after a day was deleted"

    held = etag
    @user.update!(low_mgdl: 72.0, updated_at: 2.hours.from_now)
    assert_not unchanged?(held), "after a range change"

    held = etag
    travel_to Time.utc(2026, 8, 19, 22, 30)
    assert_not unchanged?(held), "after midnight at home"

    assert_not unchanged?(etag(year: 2025))
    assert_not unchanged?(etag(metric: "low"))
  end

  test "it carries no inline style" do
    two_years

    assert_no_match(/\sstyle=/, frame.body)
  end

  test "it never looks at a reading or a treatment, and asks little of the database" do
    two_years

    seen = queries { frame }

    assert_empty seen.grep(/glucose_readings|treatments/)
    assert_operator seen.length, :<=, 5, seen.join("\n")
  end
end
