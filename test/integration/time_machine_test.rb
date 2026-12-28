require "test_helper"

class TimeMachineTest < ActionDispatch::IntegrationTest
  FRAME = { "Turbo-Frame" => "time-machine-view" }.freeze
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

  def month_frame(month, headers: {}, **params)
    get time_machine_month_path(month, **params), headers: { "Turbo-Frame" => "time-machine-month" }.merge(headers)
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

  test "Patterns holds an empty frame for it, fetched once the page is there" do
    two_years

    seen = queries { get patterns_path(length: 90) }

    assert_select "section#time-machine[data-print=hide] turbo-frame#time-machine-view[loading=lazy][src=?]",
                  "/patterns/time_machine"
    assert_select "section#time-machine .section-rule span", text: "Time machine"
    assert_select "turbo-frame#patterns #time-machine", 0
    assert_select "[id=time-machine]", 1
    assert_empty seen.grep(/strftime/), "Patterns ran the Time machine's query"
  end

  test "Patterns has a phone's box for it, and only the way back finds it open" do
    get patterns_path
    assert_select "#time-machine > button.tm-tile[aria-haspopup=dialog]", text: /Time machine/
    assert_select "#time-machine > dialog.tm-screen:not([open]) .tm-top button[aria-label=Close]"
    assert_select "#time-machine[data-up]", 0

    get patterns_path(**WAY)
    assert_select "#time-machine[data-up]"
  end

  test "it is there when the period has no readings at all" do
    day Date.new(2025, 1, 1)

    get patterns_path

    assert_select ".empty-panel"
    assert_select "turbo-frame#time-machine-view"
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

  test "a long history has a row of every year, and arrows that stop at the ends" do
    (2017..2026).each { day Date.new(it, 4, 1) }

    frame

    assert_select ".tm-strip__year", 10
    assert_select ".tm-strip__year.is-held", 3
    assert_select ".tm-strip[data-first='2017'][data-last='2026'][data-cells='5']"
    assert_select ".tm-snail", 8
    assert_select ".tm-snail:not([hidden])[data-to='2026']"
    assert_select ".tm-strip__arrow--older:not([hidden])[href*='year=2023']"
    assert_select ".tm-strip__arrow--newer:not([hidden])", 0

    frame(year: 2017)

    assert_select ".tm-snail:not([hidden])[data-to='2019']"
    assert_select ".tm-snail:not([hidden]) .tm-snail__mark", 0
    assert_select ".tm-strip__arrow--older:not([hidden])", 0
    assert_select ".tm-strip__arrow--newer:not([hidden])[href*='year=2020']"
  end

  test "the three years are kept when asked for, as long as the year is among them" do
    (2017..2026).each { day Date.new(it, 4, 1) }

    frame(year: 2022, to: 2023)

    assert_select ".tm-view[data-year='2022'][data-to='2023']"
    assert_select ".tm-snail:not([hidden])[data-to='2023']"
    assert_select ".tm-tabs a[href=?]", "/patterns/time_machine?metric=tir&to=2023&year=2022"

    [ 2026, 2015, "x" ].each do |to|
      frame(year: 2022, to: to)

      assert_select ".tm-view[data-to='2022']", 1, to.to_s
    end
  end

  test "for a phone every year is listed, newest first, a month to a row" do
    two_years
    frame

    assert_equal %w[2026 2025], css_select(".tm-list__year").map { it["data-year"] }
    assert_select ".tm-list__year[data-year='2026'] .tm-list__title small", /\A\d+% so far\z/
    assert_select ".tm-list__year[data-year='2025'] .tm-list__title small", /\A\d+%\z/

    rows = css_select(".tm-list__year[data-year='2025'] .tm-row .tm-row__name").map { it.text.split.first }
    assert_equal %w[December November October], rows.first(3)
    assert_equal "March", rows.last
    assert_select ".tm-years a.tm-years__year", count: 2
    assert_select ".tm-years a.tm-years__year.is-chosen[data-year='2026']"
  end

  test "a month's days carry what a phone's button will say" do
    two_years
    month_frame "2026-03"

    assert_select ".tm-month-days__title", "March 2026"
    assert_select "a.tm-day[data-say='Open 7 March']"
    assert_select "a.tm-open-day[data-none='Tap a day'][aria-disabled=true]:not([href])", "Tap a day"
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

  test "a month with a number opens onto its days, and one without is no link" do
    (1..3).each { day Date.new(2026, 5, it) }
    day TODAY - 3

    frame

    assert_select ".tm-year:not([hidden]) a.tm-month", 2
    assert_select "a.tm-month[href=?][data-turbo-frame=time-machine-month][aria-label=?]",
                  "/patterns/time_machine/2026-05?metric=tir", "Open May 2026, 70% in range, 3 days"
    assert_select "dialog.tm-days-dialog:not([open]) turbo-frame#time-machine-month .tm-days", 0
  end

  test "the days of a month, in weeks from Monday" do
    (Date.new(2026, 8, 10)..TODAY).each { day it, target: it == TODAY ? 40.0 : 70.0 }
    DayStat.find_by!(day: Date.new(2026, 8, 12)).destroy!

    month_frame("2026-08")

    assert_response :success
    assert_select "turbo-frame#time-machine-month .tm-month-days[data-month='2026-08'][data-small='Aug 2026']"
    assert_select ".tm-days__weekday", 7
    assert_equal 5, css_select(".tm-days > span[aria-hidden=true]:not([class])").length,
                 "1 August 2026 is a Saturday"
    assert_select "a.tm-day", 9
    assert_select ".tm-day--none", 1
    assert_select ".tm-day--outside", 9 + 12
    assert_select "a.tm-day[href=?][data-turbo-frame=_top][aria-label=?]",
                  "/days/2026-08-11?from=time-machine&metric=tir&month=2026-08", "11 August 2026: 70% in range"
    assert_select "a.tm-day[data-small='19 Aug 2026'][aria-label=?]", "19 August 2026: 40% in range, so far"
    assert_select ".tm-month-days__head a[aria-label='Back to 2026']", text: "2026" do
      assert_select "svg"
    end
  end

  test "a day's insulin and carbs are its own, today's as far as it has got" do
    day TODAY - 1
    day TODAY, bolus: 2.0, basal: 3.0, carbs: 0.0

    month_frame("2026-08", metric: "insulin")
    assert_select "a.tm-day[data-big='5 U']"

    month_frame("2026-08", metric: "carbs")
    assert_select "a.tm-day", 1
    assert_select ".tm-day--none[title=?]", "19 August 2026, no data"
  end

  test "a month with nothing to show is not there to open" do
    two_years

    [ "2024-01", "2025-01", "2026-09", "2026-13" ].each do |month|
      month_frame(month)
      assert_response :not_found, month
    end
  end

  test "a month's address is a piece of Patterns too, and is closed to strangers" do
    two_years

    get time_machine_month_path("2026-08")
    assert_redirected_to "/patterns#time-machine"

    reset!
    get time_machine_month_path("2026-08"), headers: { "Turbo-Frame" => "time-machine-month" }
    assert_response :redirect
  end

  test "asked for with a month open, it is drawn open" do
    two_years

    frame(metric: "low", year: 2026, month: "2025-03")

    assert_select ".tm-view[data-year='2025'][data-month='2025-03']"
    assert_select "dialog[open] .tm-month-days[data-month='2025-03']"
    assert_select ".tm-year:not([hidden])", 0
    assert_select ".tm-piece.is-lit", 1
    assert_select ".tm-piece.is-lit.is-picked[data-year='2025'][data-month='3']"
    assert_select ".tm-snail__small", text: "Mar 2025"
    assert_select ".tm-tabs a[href=?]", "/patterns/time_machine?metric=tir&month=2025-03&year=2025"

    frame(month: "2025-01")
    assert_select ".tm-view:not([data-month])"
    assert_select "dialog[open]", 0
  end

  test "an unchanged month costs a 304 too" do
    two_years
    held = month_frame("2026-08").headers["ETag"]

    assert_equal 304, month_frame("2026-08", headers: { "HTTP_IF_NONE_MATCH" => held }).status

    DayStat.find_by!(day: Date.new(2026, 8, 1)).update!(pct_target: 10.0, updated_at: 1.hour.from_now)
    assert_equal 200, month_frame("2026-08", headers: { "HTTP_IF_NONE_MATCH" => held }).status
  end

  WAY = { from: "time-machine", metric: "low", month: "2025-03" }.freeze
  THERE = "/patterns?from=time-machine&metric=low&month=2025-03#time-machine".freeze

  # Every link on the day page that stays on a day page.
  def day_links = css_select("a[href^='/days/']").map { it["href"] }

  test "a day opened from it goes back to it, however far it has been stepped" do
    get day_path(Date.new(2025, 3, 9), **WAY, pick: 1)

    assert_select "a.day__back[href=?][title=?]", THERE, "Back to Time machine"
    assert_select "a.day-bar__pill[href=?][aria-label=?]", THERE, "Back to Time machine" do
      assert_select "span", text: "Time machine"
    end
    assert_operator day_links.length, :>, 20, "the steps and the whole calendar"
    day_links.each { assert_includes it, "from=time-machine&length=14&metric=low&month=2025-03" }
  end

  test "a day opened any other way is as it was" do
    [ {}, { from: "somewhere", metric: "low", month: "2025-03" }, { metric: "low" } ].each do |params|
      get day_path(Date.new(2025, 3, 9), **params)

      assert_select "a.day__back[title=?]", "Back to your diary"
      assert_select "a.day-bar__pill span", text: "Diary"
      day_links.each { assert_no_match(/from=|metric=|month=/, it) }
    end
  end

  test "only a tab and a month it knows are carried" do
    get day_path(Date.new(2025, 3, 9), from: "time-machine", metric: "<script>", month: "2025-13")

    assert_select "a.day__back[href=?]", "/patterns?from=time-machine#time-machine"
  end

  test "Patterns asks for the tab and month it is coming back to, and nothing else" do
    two_years

    get patterns_path(**WAY)
    assert_select "turbo-frame#time-machine-view[src=?]", "/patterns/time_machine?metric=low&month=2025-03"

    get patterns_path(from: "somewhere", metric: "low", month: "2025-03")
    assert_select "turbo-frame#time-machine-view[src=?]", "/patterns/time_machine"

    get patterns_path
    plain = response.headers["ETag"]
    get patterns_path(**WAY), headers: { "HTTP_IF_NONE_MATCH" => plain }
    assert_response :success
  end

  test "choosing a new period on the way back does not open the month again" do
    two_years

    get patterns_path(**WAY, period: 1)

    links = css_select(".dialog__panel a[href^='/patterns']").map { it["href"] }
    assert_not_empty links
    links.each { assert_no_match(/from=|metric=|month=/, it) }
  end

  test "it carries no inline style" do
    two_years

    assert_no_match(/\sstyle=/, frame.body)
  end

  test "it never looks at a reading or a treatment, and asks little of the database" do
    two_years

    [ -> { frame }, -> { frame(month: "2026-08") }, -> { month_frame("2026-08") } ].each do |request|
      seen = queries { request.call }

      assert_empty seen.grep(/glucose_readings|treatments/)
      assert_operator seen.length, :<=, 5, seen.join("\n")
    end
  end
end
