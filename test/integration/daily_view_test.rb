require "test_helper"

class DailyViewTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 12)
    @date = Date.new(2026, 8, 18)
    @midnight = @date.in_time_zone("UTC").beginning_of_day
  end

  teardown { travel_back }

  def seed_day(readings: nil, treatments: [])
    readings ||= (0...288).map { |i| [ i * 5, 90 + (i % 40) * 4 ] }
    GlucoseReading.import(readings.map { |minute, value|
      { measured_at: @midnight + minute.minutes, value_mgdl: value,
        source_uid: "r#{minute}", day: @date }
    })
    Treatment.import(treatments) if treatments.any?
    DayStat.recompute(@date, user: @user)
  end

  # The on-board lane draws the loop's own samples and nothing else, so a day
  # without them has three charts, not four (SPEC §8.3.4).
  def seed_loop_samples
    OnBoardSample.import((0...288).map { |i|
      { sampled_at: @midnight + (i * 5).minutes, day: @date,
        iob: 1.0 + (i % 24) / 20.0, basal_iob: -0.2, bolus_iob: 1.2, cob: 12.0,
        device: "Trio", source_uid: "ds#{i}" }
    })
  end

  def bolus(minute, units, kind: "bolus")
    { occurred_at: @midnight + minute.minutes, day: @date, kind: kind, insulin: units,
      label: "Meal Bolus", source_uid: "b#{minute}" }
  end

  test "the four charts are drawn and share one time axis" do
    seed_day(treatments: [ bolus(455, 6.0), bolus(760, 5.5) ])
    seed_loop_samples

    get day_path(@date)

    assert_response :success
    assert_select ".chart", 4
    assert_select ".chart-block__head span", text: /Glucose/
    assert_select ".chart-block__head span", text: /on board/
    assert_select ".chart-block__head span", text: /Bolus/
    assert_select ".chart-block__head span", text: /Basal rate/
    # the same eight three-hourly gridlines on every chart
    assert_select ".chart line[stroke='var(--border-hairline)']", 32
    assert_select ".chart-hours span", 8
    assert_select ".chart-hours span", text: "12 am"
    assert_select ".chart-hours span", text: "9 pm"
  end

  test "one dot per reading, coloured by its bucket" do
    # 300 rather than higher: past 18 mmol/L a reading draws a caret at the
    # edge instead of a dot (SPEC §8.3.1).
    seed_day(readings: [ [ 0, 50 ], [ 5, 60 ], [ 10, 120 ], [ 15, 200 ], [ 20, 300 ] ])

    get day_path(@date)

    assert_select ".chart--glucose circle[r='2.6']", 5
    assert_select ".chart--glucose circle[fill='var(--green-500)']", 1
    assert_select ".chart--glucose circle[fill='var(--violet-500)']", 1
  end

  test "the target band and its guides are labelled in the reader's unit" do
    seed_day

    get day_path(@date)

    assert_select "text.chart__axis", text: "3.9"
    assert_select "text.chart__axis", text: "10.0"
    assert_select "text.chart__axis", text: "13.9"

    @user.update!(units: "mgdl")
    get day_path(@date)

    assert_select "text.chart__axis", text: "70"
    assert_select "text.chart__axis", text: "180"
  end

  test "the bolus chart totals every unit that went in" do
    seed_day(treatments: [ bolus(455, 6.0), bolus(760, 5.5), bolus(900, 0.3, kind: "smb") ])

    get day_path(@date)

    assert_select ".chart-block__head b", text: "11.8 U"
    assert_select ".chart--bolus rect[fill='var(--blue-500)']", 3
  end

  test "a reading off the top of the scale draws a caret and labels the axis" do
    seed_day(readings: [ [ 0, 120 ], [ 60, 400 ] ])

    get day_path(@date)

    assert_select ".chart--glucose .chart__caret", text: "^"
    assert_select "text.chart__axis", text: "18+"
  end

  test "a day with no boluses says so rather than drawing an empty axis" do
    seed_day

    get day_path(@date)

    assert_select ".chart-block__head b", text: "no boluses"
  end

  test "the basal chart draws a step line and says how much was delivered" do
    profile = BasalProfile.create!(starts_at: @midnight - 30.days, source_uid: "p1",
                                  schedule: [ { "minutes" => 0, "rate" => 0.8 } ])
    seed_day(treatments: [
      { occurred_at: @midnight + 8.hours, day: @date, kind: "temp_basal", rate: 1.5,
        duration_min: 120.0, automatic: true, source_uid: "tb1" }
    ])

    get day_path(@date)

    assert profile.persisted?
    assert_select ".chart--basal path[stroke='var(--blue-400)']"
    assert_select ".chart--basal path[fill='var(--tint-cool-blue)']"
    assert_select ".chart-block__head b", text: /U delivered/
  end

  test "the scrub is handed the samples it needs and nothing more" do
    seed_day(readings: [ [ 0, 120 ], [ 5, 130 ] ], treatments: [ bolus(455, 6.0) ])

    get day_path(@date)

    assert_select ".day-charts[data-chart-scrub-readings-value=?]", "[[0,120],[5,130]]"
    assert_select ".day-charts[data-chart-scrub-boluses-value=?]", "[[455,6.0]]"
    assert_select ".day-charts[data-chart-scrub-unit-value=?]", "mmol/L"
  end

  test "the header steps a day at a time and never into the future" do
    seed_day

    get day_path(@date)

    assert_select "a[rel=prev][href*=?]", (@date - 1).iso8601
    assert_select "a[rel=next][href*=?]", (@date + 1).iso8601
    assert_select "a.pill", text: "Today"

    get day_path(Current.today)
    assert_select "a[rel=next]", 0
    # The label reads "Today" on today, so the pill is the one to count.
    assert_select "a.pill", text: "Today", count: 0
  end

  test "the day label reads today and yesterday by name" do
    seed_day

    get day_path(Current.today)
    assert_select ".period__label", text: "Today"

    get day_path(Current.today - 1)
    assert_select ".period__label", text: "Yesterday"

    get day_path(@date)
    assert_select ".period__label", text: "Tue, 18 Aug"
  end

  # Below 700px the header is the Diary pill and the date chip, and the stepper
  # is the desktop's (SPEC §8.3.7). Both are in the page and CSS shows one, so
  # what rack-test can say is that the desktop's is as it was and the phone's
  # is beside it.
  test "the header carries the phone's bar beside the desktop stepper" do
    seed_day

    get day_path(@date, length: 90, start: "2026-06-01")

    assert_select ".shell.shell--day"
    assert_select ".app-header .period .period__label", text: "Tue, 18 Aug"
    assert_select ".day__title--long", text: "Tuesday, August 18"
    assert_select "a.day__back", 1
    assert_select ".tabs-wrap .tabs"
    assert_select ".app-header .day-bar" do
      # The way back chooses the day it came from, beside the period (SPEC §8.2).
      assert_select "a.day-bar__pill[href=?]",
                    diary_path(length: 90, start: "2026-06-01", selected: @date.iso8601),
                    text: "Diary"
      assert_select "a.day-bar__chip[href*=?]", "pick=1", text: "Aug 18"
      assert_select "a.day-bar__chip[href*=?]", "start=2026-06-01"
      assert_select "a.day-bar__chip[href*=?]", "length=90"
    end
  end

  # Only the phone's arrow carries the day. The desktop's has no card to choose
  # a day for, and the tabs carry the period and never a day, so leaving by a tab
  # and coming back starts from the newest day again (SPEC §8.2 item 5).
  test "only the phone's way back carries the day, not the desktop arrow or the tabs" do
    seed_day

    get day_path(@date, length: 90, start: "2026-06-01")

    assert_select "a.day__back[href=?]", diary_path(length: 90, start: "2026-06-01")
    assert_select ".tabs a[href*=?]", "selected", 0
  end

  # The design's Diary pill is "‹ Diary": a chevron, then the word. It was a grid
  # icon for a while.
  test "the Diary pill wears a back chevron before the word" do
    seed_day

    get day_path(@date)

    assert_select "a.day-bar__pill[aria-label=?]", "Back to your diary" do
      assert_select "svg.day-bar__glyph path[d^=?]", "M10 3.2", 1, "a chevron pointing back"
      assert_select "svg rect", 0
      assert_select "span", text: "Diary"
    end
    assert_select "a.day-bar__chip svg rect", minimum: 1, message: "the calendar chip keeps its own icon"
  end

  test "the chip adds the year only when the day is not this year's" do
    get day_path(Date.new(2025, 8, 19))

    assert_select "a.day-bar__chip", text: "Aug 19, 2025"
  end

  test "the title says today, yesterday or the weekday, and opens the picker" do
    seed_day

    get day_path(Current.today)
    assert_select "a.day__title--short[href*=?]", "pick=1", text: "Today"

    get day_path(Current.today - 1)
    assert_select "a.day__title--short", text: "Yesterday"

    get day_path(@date, length: 14)
    assert_select "a.day__title--short[href*=?]", "pick=1", text: "Tuesday"
    assert_select "a.day__title--short[href*=?]", "length=14"
  end

  test "the title row steps a day, and the later day is dead on today" do
    seed_day

    get day_path(@date, length: 14)
    assert_select ".day__pager a.day__step[aria-label=?][href*=?]", "The day before", (@date - 1).iso8601
    assert_select ".day__pager a.day__step[aria-label=?][href*=?]", "The day after", (@date + 1).iso8601
    assert_select ".day__pager a.day__step[href*=?]", "length=14", 2
    assert_select ".day__step--off", 0

    get day_path(Current.today)
    assert_select ".day__pager a.day__step", 1
    assert_select ".day__pager span.day__step--off[aria-disabled=true]", 1
  end

  # It carries the id the tag stream replaces, so a second copy would be a
  # second target for a stream that can only fill one.
  test "the tags are in the page once, with the one id the stream aims at" do
    seed_day
    DayTag.create!(tag: Tag.create!(name: "Travel"), day: @date)

    get day_path(@date)

    assert_select ".day__tags", 1
    assert_select "[id=?]", "day-tags-#{@date.iso8601}", 1
    assert_select ".day__chips .tag-chip", 1
  end

  # The phone's header has no Today pill, so the picker carries one, on another
  # day only. CSS shows it below 700px; the desktop has the pill in its stepper.
  test "the picker offers Today at its foot on any day but today" do
    seed_day

    get day_path(@date, pick: 1, length: 14)
    assert_select "dialog[open] .dialog__body a.dialog__today[href*=?][data-turbo-frame=?]",
                  Current.today.iso8601, "_top", text: "Today"
    assert_select "a.dialog__today[href*=?]", "length=14"

    get day_path(Current.today, pick: 1)
    assert_select "dialog[open]"
    assert_select "a.dialog__today", 0
  end

  # The design opens the same calendar dialog from a day's label, without the
  # period parts: no length chips, no Save, and tapping a day goes there.
  test "the day label opens a picker that jumps to another day" do
    seed_day

    get day_path(@date)

    assert_select ".period__label[href*=?]", "pick=1"
    assert_select "dialog[open]", 0

    get day_path(@date, pick: 1)

    assert_select "dialog[open] .dialog__head span", text: "Pick a day"
    assert_select "dialog[open] .meta", text: "Tap a day"
    assert_select "dialog[open] .chip", 0, "no length chips on a day"
    assert_select "dialog[open] .dialog__foot", 0, "and nothing to save"
    assert_select ".mini-calendar .is-edge", text: @date.day.to_s
    assert_select ".mini-calendar a[href*=?]", day_path(@date - 2, {}).split("?").first
  end

  test "the picker walks months without leaving the day" do
    seed_day

    get day_path(@date, pick: 1, cal: "2026-06")

    assert_select ".menu__button", text: /June/
    assert_select ".month-step[href*=?]", "cal=2026-05"
    assert_select ".month-step[href*=?]", "cal=2026-07"
    # Drawn, like every other arrow: no typed glyph in the steps or the menus.
    assert_select ".month-step svg", 2
    assert_select ".menu__button i svg", 2
    assert_select ".month-step", text: /[‹›]/, count: 0
    assert_select ".menu__button", text: /▾/, count: 0
  end

  test "back to the diary keeps the window you came from" do
    seed_day

    get day_path(@date, length: 90, start: "2026-06-01")

    assert_select "a[href=?]", diary_path(length: 90, start: "2026-06-01")
  end

  test "the rail is computed for that one day" do
    seed_day(readings: Array.new(20) { |i| [ i * 5, 120 ] },
             treatments: [ bolus(455, 6.0) ])

    get day_path(@date)

    assert_select ".rail-tile__label", text: "Insulin"
    assert_select ".rail-tile--tir .rail-tile__big b", text: "100"
  end

  test "a day the sensor missed says so" do
    get day_path(@date)

    assert_response :success
    assert_select ".empty-panel .meta", text: /No readings landed/
    assert_select ".chart", 0
  end

  test "tags for the day are shown" do
    Tag.seed_library!
    DayTag.create!(tag: Tag.find_by!(name: "Exercise"), day: @date)
    seed_day

    get day_path(@date)

    assert_select ".day__tags .tag-chip span", text: "Exercise"
  end

  test "a day outside any stored data still renders" do
    get day_path(Date.new(2020, 1, 1))

    assert_response :success
  end

  test "a nonsense date is not found" do
    get "/days/not-a-date"

    assert_response :not_found
  end

  test "the daily view reads only that day" do
    seed_day
    GlucoseReading.import([ { measured_at: @midnight - 5.days, value_mgdl: 120,
                              source_uid: "other", day: @date - 5 } ])

    queries = []
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries << payload[:sql] if payload[:name].to_s.exclude?("SCHEMA")
    end
    get day_path(@date)
    ActiveSupport::Notifications.unsubscribe(subscription)

    reading_queries = queries.grep(/FROM "glucose_readings"/).grep_v(HEADER_FRESHNESS_QUERIES)
    assert_equal 1, reading_queries.length, "one bounded query, not a scan per chart"
    assert_match(/"day" = /, reading_queries.first)
  end

  # ---- today ends at now (SPEC §8.3) -----------------------------------

  test "today draws four markers and a past day none" do
    seed_today

    get day_path(Current.today)

    assert_select ".now-marker", count: 4
    assert_select ".day__today", text: "today"

    get day_path(Current.today - 1)

    assert_select ".now-marker", count: 0
    assert_select ".day__today", count: 0
  end

  test "stale light greys every pill" do
    # Minutes are the unit only where the AID uploads as it runs; Sidecar's
    # staleness is measured against the poll (SPEC §7.2).
    Current.user.update!(source_mode: "default", aid_app: "trio")
    seed_today(minutes_ago: 3)

    get day_path(Current.today)

    assert_select ".now-pill", minimum: 1
    assert_select ".now-pill--stale", count: 0
    assert_select ".end-circle--stale", count: 0
    # The phone's number says the same thing, and greys with the pill.
    assert_select ".day-phone[data-stale]", count: 0

    travel 20.minutes
    get day_path(Current.today)

    assert_select ".now-pill--stale", minimum: 1
    assert_select ".end-circle--stale", count: 1
    assert_select ".day-phone[data-stale]", count: 1
  end

  # The slide the day arrives on is the diary's to give (SPEC §8.3): a class in
  # this page would be replayed every time the page was rendered, a reload
  # included, which slid the whole day down and back for nothing.
  test "the day view does not carry its own entrance animation" do
    seed_day

    get day_path(@date)

    assert_select ".card__body.day"
    assert_select ".card__body.view-rise", 0
  end

  # ---- the adjustments lane (SPEC §8.3.5) ------------------------------

  def adjustment(minute:, duration: 120, kind: "override", label: "Charging",
                 day: @date, **extra)
    { occurred_at: @midnight + minute.minutes, day: day, kind: kind, label: label,
      duration_min: duration&.to_f,
      source_uid: "adj-#{minute}-#{label}" }.merge(extra)
  end

  test "one dashed pill per adjustment, on the plot's own x scale" do
    seed_day(treatments: [
      adjustment(minute: 600, duration: 240, label: "Charging"),
      adjustment(minute: 1020, duration: 60, label: "Walk", kind: "temp_target")
    ])

    get day_path(@date)

    assert_response :success
    assert_select "[data-chart='glucose'] .adjust-lane .adjust-lane__pill", 2
    assert_select ".adjust-lane__pill[x=?]", Charts::DayGeometry.x(600).to_s
    # Dashed on purpose: an instruction to the loop is not measured data.
    assert_select ".adjust-lane__pill[stroke-dasharray]", 0,
                  "the dash is CSS, so a hover costs no JavaScript"
  end

  test "each pill carries everything its card says" do
    seed_day(treatments: [
      adjustment(minute: 1320, duration: 90, label: "🌙 Sleep", percentage: 80.0,
                 target_low: 100.0, target_high: 120.0)
    ])

    get day_path(@date)

    pill = css_select(".adjust-lane__pill").sole
    assert_equal "Adjustment", pill["data-adj-family"]
    assert_equal "🌙 Sleep", pill["data-adj-name"]
    assert_equal "10:00 – 11:30 pm", pill["data-adj-when"]
    assert_equal [ [ "Duration", "1h 30m" ], [ "Insulin", "80% of usual" ],
                   [ "Target", "5.5–6.7 mmol/L" ] ],
                 JSON.parse(pill["data-adj-rows"])
    assert_match "chart-scrub#adjustEnter", pill["data-action"]
    assert_match "chart-scrub#adjustLeave", pill["data-action"]
  end

  test "the card is an empty shell in the glucose tooltip's family" do
    seed_day(treatments: [ adjustment(minute: 600) ])

    get day_path(@date)

    assert_select ".adjust-lane .chart-tip.chart-tip--adjust[hidden]", 1
    assert_select "[data-adjust-tip-family]", 1
    assert_select "[data-adjust-tip-name]", 1
    assert_select "[data-adjust-tip-when]", 1
    assert_select "[data-adjust-tip-metrics]", 1
  end

  # The lane says what the loop was told to aim at; the plot does not. The band
  # followed a temp target's ceiling for a while (SPEC §8.3.5) and a step with a
  # dashed edge across the middle of the trace read worse than the thing it was
  # correcting for.
  test "a temp target moves nothing on the plot itself" do
    seed_day(treatments: [
      adjustment(minute: 600, duration: 60, label: "Walk", kind: "temp_target",
                 target_low: 144.0, target_high: 144.0)
    ])

    get day_path(@date)

    assert_select ".adjust-lane__pill", 1, "the lane still draws it"
    assert_select ".chart--glucose rect[fill='var(--white)']", 1
    assert_select ".chart--glucose rect[fill='var(--white)'][x=?][width=?]", "46", "954"
    assert_select ".chart--glucose line[stroke='var(--green-500)']", 0
  end

  # Absence of pills is the message: no lane element at all, and the hour
  # labels tuck up under the trace (Timeline.md §1, §6).
  test "a day with no adjustments has no lane and tucks its hour labels up" do
    seed_day(treatments: [ bolus(455, 6.0) ])

    get day_path(@date)

    assert_response :success
    assert_select ".adjust-lane", 0
    assert_select ".chart-block--laned", 0
    assert_select ".chart-hours span", 8, "the labels are still there, and still eight"
    assert_select ".day-charts[data-chart-scrub-adjustments-value=?]", "[]"
  end

  test "a run in from yesterday is clipped to the plot's left edge" do
    seed_day(treatments: [
      adjustment(minute: -90, duration: 450, label: "Sleep", day: @date - 1)
    ])

    get day_path(@date)

    pill = css_select(".adjust-lane__pill").sole
    assert_equal Charts::DayGeometry::GUTTER, pill["x"].to_f
    assert_equal "12:00 – 6:00 am, from yesterday", pill["data-adj-when"]
  end

  # The same day on the 24-hour clock (SPEC §4.9): the axis, the pill, and the
  # value the browser writes the scrub bar and the cards with.
  test "a 24-hour account reads the day on the 24-hour clock" do
    @user.update!(clock: "24h")
    seed_day(treatments: [ adjustment(minute: 1320, duration: 90, label: "🌙 Sleep") ])

    get day_path(@date)

    assert_equal [ "00:00", "03:00", "06:00", "09:00", "12:00", "15:00", "18:00", "21:00" ],
                 css_select(".chart-hours span").map { it.text.strip }.first(8)
    assert_equal "22:00 – 23:30", css_select(".adjust-lane__pill").sole["data-adj-when"]
    assert_select ".day-charts[data-chart-scrub-clock-value=?]", "24h"
  end

  # Every etag on a page that writes a time carries the account's
  # `updated_at`, and the clock is a column on it — so a switch is never
  # answered with a cached page in the other clock (SPEC §4.9, §11.6).
  test "switching the clock turns the day's etag over" do
    seed_day

    get day_path(@date)
    etag = response.headers["ETag"]
    get day_path(@date), headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified

    patch profile_path, params: { user: { clock: "24h" } }
    get day_path(@date), headers: { "HTTP_IF_NONE_MATCH" => etag }

    assert_response :success
    assert_select ".chart-hours span", text: "21:00"
  end

  test "switching the clock turns the diary's etag over" do
    seed_day

    get root_path
    etag = response.headers["ETag"]
    get root_path, headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :not_modified

    patch profile_path, params: { user: { clock: "24h" } }
    get root_path, headers: { "HTTP_IF_NONE_MATCH" => etag }

    assert_response :success
  end

  # A trip moves which day and hour every reading is filed and drawn under,
  # and the page's etag carries the account's `updated_at`: saving one has to
  # touch it (SPEC §3.23).
  test "adding a trip turns the day's and the diary's etags over" do
    seed_day

    etags = [ day_path(@date), root_path ].index_with do |path|
      get path
      response.headers["ETag"].tap { get path, headers: { "HTTP_IF_NONE_MATCH" => it } }
                              .tap { assert_response :not_modified }
    end

    ZonePeriod.create!(kind: "trip", zone: "Asia/Tokyo", city: "Tokyo",
                       starts_at: @date.in_time_zone("Asia/Tokyo").beginning_of_day - 2.days,
                       ends_at: @date.in_time_zone("Europe/Oslo").beginning_of_day + 3.days)

    etags.each do |path, etag|
      get path, headers: { "HTTP_IF_NONE_MATCH" => etag }
      assert_response :success, path
    end
  end

  test "a run with no end time reaches the right edge and says so" do
    seed_day(treatments: [
      adjustment(minute: 1260, duration: nil, indefinite: true, label: "Cruise")
    ])

    get day_path(@date)

    pill = css_select(".adjust-lane__pill").sole
    assert_equal Charts::DayGeometry::WIDTH,
                 (pill["x"].to_f + pill["width"].to_f).round
    assert_equal [ [ "Ends", "no end time set" ] ], JSON.parse(pill["data-adj-rows"])
  end

  test "today names the adjustment running now, under the glucose pill" do
    seed_today(minutes_ago: 3)
    start = Time.current - 30.minutes
    Treatment.import([ { occurred_at: start, day: Current.today, kind: "override",
                         label: "Exercise", duration_min: 90.0, source_uid: "run-now" } ])

    get day_path(Current.today)

    assert_select "[data-chart='glucose'] .now-pill--adjust .now-pill__text", text: "Exercise"
    assert_select ".phone-chip:not([hidden]) [data-day-phone-target=chipName]", text: "Exercise"
    assert_select ".now-pill--adjust", 1, "only the glucose chart carries it"

    travel 2.hours
    get day_path(Current.today)

    assert_select ".now-pill--adjust", 0, "nothing runs once it has ended"
    assert_select ".phone-chip[hidden]", 1
    assert_select ".adjust-lane__pill", 1, "the lane still shows where it ran"
  end

  # The HTML copy of the pill that took its place in a chart's heading on a
  # phone is not drawn any more: the phone has its own drawing (SPEC §8.3.7).
  test "the desktop's chart headings carry no second copy of the pills" do
    seed_today(minutes_ago: 3)
    OnBoardSample.import([ { sampled_at: Time.current - 2.minutes, day: Current.today, iob: 1.5, cob: 20.0,
                             source_uid: "tds-chip" } ])

    get day_path(Current.today)

    assert_select ".day-charts--wide .chart-block__head .now-chip", 0
    assert_select ".day-charts--wide .chart-block__head .chart-legend", minimum: 2
    assert_select ".now-pill", minimum: 1
  end

  test "a past day names no running adjustment" do
    seed_day(treatments: [ adjustment(minute: 1260, duration: nil, indefinite: true,
                                      label: "Cruise") ])

    get day_path(@date)

    assert_select ".now-pill--adjust", 0
    assert_select ".phone-chip[hidden]", 1
  end

  test "the scrub bar gains an adjustment slot only on a day that has one" do
    seed_day(treatments: [ adjustment(minute: 600, duration: 240, label: "Charging") ])

    get day_path(@date)

    assert_select ".scrub-bar__stat--adjust", 1
    assert_select ".day-charts[data-chart-scrub-adjustments-value=?]",
                  '[[600,840,"Charging"]]'

    Treatment.delete_all
    seed_day(treatments: [ bolus(455, 6.0) ])
    get day_path(@date)

    assert_select ".scrub-bar__stat--adjust", 0
  end

  # `day_stats` knows nothing about adjustments, so nothing else in the day's
  # key would notice one landing (SPEC §8.3).
  test "an adjustment landing changes the etag" do
    seed_day
    get day_path(@date)
    before = response.headers["ETag"]

    get day_path(@date), headers: { "If-None-Match" => before }
    assert_response :not_modified

    Treatment.import([ adjustment(minute: 600, duration: 240) ])
    get day_path(@date), headers: { "If-None-Match" => before }

    assert_response :success
    assert_not_equal before, response.headers["ETag"]
  end

  test "a cancelled run of no length draws nothing" do
    seed_day(treatments: [ adjustment(minute: 600, duration: 0, kind: "temp_target",
                                      label: "Eating Soon") ])

    get day_path(@date)

    assert_select ".adjust-lane", 0
  end

  test "the charts stack in the order glucose, on board, basal, bolus" do
    seed_today

    get day_path(Current.today)

    stack = css_select(".day-charts__stack .chart-block").map { it["data-chart"] }

    assert_equal %w[glucose onboard basal bolus], stack
  end

  # Below 700px the page shows a second drawing of the same day (SPEC §8.3.7).
  # Rack-test has no CSS, so what is held here is that the two trees sit side by
  # side without borrowing each other's names: tests count `.chart` and the rest
  # on the desktop's, and `days/_tags` is drawn once.
  test "the phone's drawing sits beside the desktop's and shares none of its names" do
    @user.update!(count_carbs: true)
    seed_day(treatments: [ bolus(455, 6.0) ])
    seed_loop_samples

    get day_path(@date)

    assert_select ".day-charts.day-charts--wide .chart", 4
    assert_select ".day-phone"
    assert_select ".day-phone .chart, .day-phone .chart-block, .day-phone .now-marker, .day-phone .chart-hours", 0
    assert_select ".day-phone [id]", 0
    assert_select ".day-phone .phone-plot", 4
    assert_select ".day-phone .phone-title", text: "Glucose"
    assert_select ".day-phone .phone-title", text: "On board"
    assert_select ".day-phone .phone-title", text: "Basal"
    assert_select ".day-phone .phone-title", text: "Bolus"
    assert_select ".day-tags, .day__tags", 1
  end

  test "no loop samples, no on-board plot and no heading on the phone either" do
    seed_day

    get day_path(@date)

    assert_select ".day-phone .phone-plot", 3
    assert_select ".day-phone .phone-plot--onboard", 0
    assert_select ".day-phone .phone-title", text: /on board/i, count: 0
  end

  test "with carbs off the on-board heading says insulin, with one value" do
    @user.update!(count_carbs: false)
    seed_day
    seed_loop_samples

    get day_path(@date)

    assert_select ".day-phone .phone-title", text: "Insulin on board"
    assert_select ".day-phone .phone-value--cob", 0
    assert_select ".day-phone .phone-value--iob", text: "IOB"
    assert_select ".day-phone .phone-cob, .day-phone .phone-cob-area", 0
  end

  test "a finished day is drawn whole with a six-hourly axis, and keeps its cursor to itself" do
    seed_day

    get day_path(@date)

    assert_select ".day-phone .phone-axis__label", text: "12 am"
    assert_select ".day-phone .phone-axis__label", 4
    assert_select ".day-phone .phone-axis__label", text: "6 pm"
    assert_select ".day-phone .phone-cursor__line[hidden]", 1
    assert_select ".day-phone .phone-ring:not([hidden])", 0
  end

  test "one dot per reading is thinned where three pixels would hold two" do
    seed_day

    get day_path(@date)

    assert_select ".day-phone .phone-plot--glucose circle:not(.phone-ring)", 96
    assert_select ".day-phone .phone-plot--glucose .phone-guide", 2
    # The two lines are the person's own range, and the heading says so. The plot
    # carries no numbers: the cursor's line and the trace ran through them.
    assert_select ".day-phone .phone-head .phone-note", text: "Target 3.9 to 10.0"
    assert_select ".day-phone .phone-plot--glucose text", 0
  end

  test "a reading off the scale is a caret on the phone too, and the axis says so" do
    seed_day(readings: [ [ 100, 126 ], [ 200, 500 ], [ 300, 30 ] ])

    get day_path(@date)

    assert_select ".day-phone .phone-plot--glucose circle:not(.phone-ring)", 1
    assert_select ".day-phone .phone-caret", 2
    assert_select ".day-phone .phone-head .phone-note", text: "^ 18+"
    assert_select ".day-phone .phone-head .phone-note", text: "Target 3.9 to 10.0"
  end

  test "today is drawn so far, with the line for now and the ring on the newest reading" do
    travel_to Time.utc(2026, 8, 21, 10, 7)
    seed_today

    get day_path(Current.today)

    # 10:07 is minute 607: the next three-hour mark is 12:00, a 720-minute window.
    assert_select ".day-phone .phone-axis__label", text: "12 am"
    assert_select ".day-phone .phone-axis__label", text: "9 am"
    assert_select ".day-phone .phone-axis__label", text: "12 pm", count: 0
    assert_select ".day-phone .phone-cursor__line:not([hidden])", 1
    assert_select ".day-phone .phone-cursor__line[x1=?]", "#{(607 / 720.0 * 100).round(2)}%"
    assert_select ".day-phone .phone-ring:not([hidden])", 1
    assert_select ".day-phone .phone-ring[stroke=?]", Glucose::Buckets.fill(:target)
  end

  test "a quiet loop greys the ring" do
    travel_to Time.utc(2026, 8, 21, 10, 7)
    seed_today(minutes_ago: 40)

    get day_path(Current.today)

    assert_select ".day-phone .phone-ring[stroke=?]", "var(--ink-300)"
  end

  test "the bolus plot draws a line per dose, as wide as its bar" do
    seed_day(treatments: [ bolus(455, 6.0), bolus(760, 1.0, kind: "smb").merge(automatic: true) ])

    get day_path(@date)

    assert_select ".day-phone .phone-dose", 2
    assert_select ".day-phone .phone-dose[stroke-width=?]", "5", 1
    assert_select ".day-phone .phone-dose[stroke-width=?]", "3", 1
  end

  test "the on-board and basal paths stretch and their strokes do not" do
    seed_day
    seed_loop_samples

    get day_path(@date)

    # Each of the two stretched plots is two layers: what the cursor's line is
    # seen across, and the data that cuts through it.
    assert_select ".day-phone svg[preserveAspectRatio=none]", 4
    assert_select ".day-phone svg.phone-svg--under", 4
    assert_select ".day-phone svg.phone-svg--over", 4
    assert_select ".day-phone svg[preserveAspectRatio=none] path[vector-effect=non-scaling-stroke]", minimum: 2
    assert_select ".day-phone .phone-svg:not([viewBox]) circle, .day-phone .phone-svg:not([viewBox]) text", minimum: 1
  end

  # ---- the phone's reading block (SPEC §8.3.7) ---------------------------------

  test "today's big number is the newest reading, in its range colour, saying Now" do
    seed_today(minutes_ago: 3)

    get day_path(Current.today)

    assert_select ".day-phone .phone-readout__value[data-tone=target]", text: "7.0"
    assert_select ".day-phone .phone-readout__unit", text: "mmol/L"
    assert_select ".day-phone .phone-readout__when [data-day-phone-target=when]", text: "Now"
    # The hint is gone from the phone: the first drag teaches itself.
    assert_select ".day-phone", text: /Drag across/, count: 0
    assert_select ".day-phone[data-stale]", 0
    assert_select ".day-phone .phone-readout__legend svg", 5
  end

  test "from six minutes the age is said, and from fifteen the number greys" do
    seed_today(minutes_ago: 9)
    get day_path(Current.today)
    assert_select ".phone-readout__when [data-day-phone-target=when]", text: /\A\d+ min ago\z/
    assert_select ".phone-readout__value[data-tone=target]"
    assert_select ".day-phone[data-stale]", 0

    travel 12.minutes
    get day_path(Current.today)
    assert_select ".phone-readout__when [data-day-phone-target=when]", text: /\A\d\d min ago\z/
    assert_select ".phone-readout__value[data-tone=stale]", text: "7.0"
    assert_select ".day-phone[data-stale]", 1
  end

  test "a reading at the sensor's ceiling says HIGH on the phone too" do
    seed_today
    GlucoseReading.where(day: Current.today).order(:measured_at).last.update!(value_mgdl: 420)

    get day_path(Current.today)

    assert_select ".phone-readout__value[data-tone=vhigh]", text: "HIGH"
    assert_select ".phone-readout__when [data-day-phone-target=when]", text: "Now · above 22.2 mmol/L"
  end

  test "a finished day's big number is its average, and says so" do
    seed_day

    get day_path(@date)

    stat = DayStat.find_by!(day: @date)
    assert_select ".phone-readout__value", text: Glucose::Units.format(stat.avg_mgdl, units: "mmol")
    assert_select ".phone-readout__when [data-day-phone-target=when]", text: "Day average"
    assert_select ".phone-readout__when .phone-chip[hidden]", 1, "no running adjustment on a finished day"
  end

  test "the number is in the reader's unit" do
    @user.update!(units: "mgdl")
    seed_today

    get day_path(Current.today)

    assert_select ".phone-readout__value", text: "126"
    assert_select ".phone-readout__unit", text: "mg/dL"
    assert_select ".day-phone .phone-head .phone-note", text: "Target 70 to 180"
  end

  test "today names the adjustment running now beside the number" do
    seed_today(minutes_ago: 3)
    Treatment.import([ { occurred_at: Time.current - 30.minutes, day: Current.today, kind: "override",
                         label: "Exercise", duration_min: 90.0, source_uid: "run-now" } ])

    get day_path(Current.today)

    assert_select ".phone-chip:not([hidden]) [data-day-phone-target=chipName]", text: "Exercise"
    assert_select ".phone-chip[data-idle=?]", "Exercise"

    travel 2.hours
    get day_path(Current.today)
    assert_select ".phone-chip[hidden]", 1, "nothing runs once it has ended"
  end

  # The scrub puts the idle strings back from these, so each live piece has to
  # carry exactly what it shows.
  test "every live piece carries its idle text, and says the same thing" do
    seed_today
    OnBoardSample.import([ { sampled_at: Time.current - 2.minutes, day: Current.today, iob: 1.5, cob: 20.0,
                             source_uid: "tds-2" } ])
    @user.update!(count_carbs: true)

    get day_path(Current.today)

    targets = css_select(".day-phone [data-day-phone-target][data-idle]")
    assert_operator targets.length, :>=, 8
    targets.each do |node|
      assert_equal node["data-idle"], node.text.strip, "#{node['data-day-phone-target']} should say its idle text"
    end
    assert_select ".phone-value--iob[data-idle=?]", "1.5 U"
    assert_select ".phone-value--cob[data-idle=?]", "20 g"
    assert_select "[data-day-phone-target=basalTotal][data-idle*=?]", "U so far"
  end

  test "a finished day's headings are the keys and the totals" do
    seed_day(treatments: [ bolus(455, 6.0) ])
    seed_loop_samples
    @user.update!(count_carbs: true)

    get day_path(@date)

    assert_select "[data-day-phone-target=iob]", text: "IOB"
    assert_select "[data-day-phone-target=cob]", text: "COB"
    assert_select "[data-day-phone-target=bolusTotal]", text: "6.0 U"
    assert_select "[data-day-phone-target=bolusDose][hidden]", 1, "a dose is named in the heading, once a finger is on it"
    assert_select ".phone-plot--bolus text", 0, "the plot carries no number of its own"
    assert_select "[data-day-phone-target=basalTotal]", text: /U delivered\z/
    assert_select "[data-day-phone-target=basalRate][hidden]", 1
  end

  test "a quiet loop greys the phone's values and its ring, as it greys the desktop's pills" do
    Current.user.update!(source_mode: "default", aid_app: "trio")
    seed_today(minutes_ago: 3)

    get day_path(Current.today)
    assert_select ".day-phone[data-stale]", 0

    travel 20.minutes
    get day_path(Current.today)

    assert_select ".day-phone[data-stale]", 1
    assert_select ".phone-readout__value[data-tone=stale]"
    assert_select ".phone-ring[stroke=?]", "var(--ink-300)"
  end

  # ---- the phone's lane and its popup (SPEC §8.3.5, §8.3.7) ------------------

  def seed_runs
    seed_day(treatments: [
      adjustment(minute: -90, duration: 450, label: "Sleep", day: @date - 1),
      adjustment(minute: 600, duration: 240, label: "Charging", percentage: 130.0,
                 target_low: 90.0, target_high: 108.0),
      adjustment(minute: 660, duration: 60, kind: "temp_target", label: "Walk",
                 target_low: 144.0, target_high: 144.0),
      adjustment(minute: 1260, duration: nil, indefinite: true, label: "Cruise")
    ])
  end

  test "a day with no adjustments draws no lane on the phone, and no empty strip" do
    seed_day

    get day_path(@date)

    assert_select ".day-phone .phone-lane", 0
    assert_select ".day-phone .phone-pill", 0
  end

  test "each pill is placed in percent of the window and stacks as the desktop's do" do
    seed_runs

    get day_path(@date)

    # Two rows of 30px: Walk sits inside Charging.
    assert_select ".day-phone .phone-lane[height=?]", "60"
    assert_select ".day-phone .phone-pill", 4
    assert_select ".day-phone .phone-pill[aria-label*=Charging][x=?][y=?]", "#{(600 / 1440.0 * 100).round(2)}%", "0"
    assert_select ".day-phone .phone-pill[aria-label*=Walk][y=?]", "30"
    # A run in from yesterday starts at the left edge.
    assert_select ".day-phone .phone-pill[aria-label*=Sleep][x=?]", "0.0%"
    # Cruise has no end time: it runs to the right edge.
    cruise = css_select(".day-phone .phone-pill[aria-label*=Cruise]").first
    assert_in_delta 100.0, cruise["x"].to_f + cruise["width"].to_f, 0.05
  end

  test "a pill is hittable by a thumb: a thirty-pixel row, and 32px wide at the least" do
    seed_runs

    get day_path(@date)

    assert_select ".day-phone .phone-pill[height=?]", "30", 4
    assert_select ".day-phone .phone-pill .phone-pill__shape[height=?][rx=?]", "14", "7", 4
    assert_select ".day-phone .phone-pill .phone-pill__hit[width=?]", "32", 4
    assert_select ".day-phone .phone-pill[role=button][tabindex=?]", "0", 4
  end

  # The point of carrying them is that the card and the popup cannot disagree.
  test "the popup says what the desktop card says, word for word" do
    seed_runs

    get day_path(@date)

    desktop = css_select(".adjust-lane__pill").to_h do |pill|
      [ pill["data-adj-name"], pill.attributes.slice("data-adj-family", "data-adj-when", "data-adj-rows").transform_values(&:value) ]
    end
    phone = css_select(".day-phone .phone-pill").to_h do |pill|
      [ pill["data-detail-name"], pill.attributes.slice("data-detail-family", "data-detail-when", "data-detail-rows").transform_values(&:value) ]
    end

    assert_equal 4, desktop.length
    assert_equal desktop.keys.sort, phone.keys.sort
    desktop.each do |name, strings|
      assert_equal strings["data-adj-family"], phone[name]["data-detail-family"], name
      assert_equal strings["data-adj-when"], phone[name]["data-detail-when"], name
      assert_equal strings["data-adj-rows"], phone[name]["data-detail-rows"], name
    end
    assert_equal "Cruise", phone.keys.find { it == "Cruise" }
    assert_includes JSON.parse(phone["Cruise"]["data-detail-rows"]), [ "Ends", "no end time set" ]
  end

  test "there is one popup, empty until a tap fills it, in the dialog family" do
    seed_runs

    get day_path(@date)

    assert_select "dialog.dialog.dialog--detail", 1
    assert_select "dialog.dialog--detail[data-controller=dialog]"
    assert_select "dialog.dialog--detail .dialog__close[aria-label=Close]", 1
    assert_select "dialog.dialog--detail [data-day-phone-target=detailName]", text: ""
    assert_select "dialog.dialog--detail[open]", 0
  end

  test "on today the chip naming what is running carries its popup" do
    seed_today(minutes_ago: 3)
    Treatment.import([ { occurred_at: Time.current - 30.minutes, day: Current.today, kind: "override",
                         label: "Exercise", duration_min: 90.0, percentage: 80.0, source_uid: "run-now" } ])

    get day_path(Current.today)

    chip = css_select("button.phone-chip").first
    assert_equal "Exercise", chip["data-detail-name"]
    assert_equal "Adjustment", chip["data-detail-family"]
    assert_includes JSON.parse(chip["data-detail-rows"]), [ "Insulin", "80% of usual" ]
    assert_match(/click->day-phone#openDetail/, chip["data-action"])

    pill = css_select(".day-phone .phone-pill").first
    assert_equal chip["data-detail-when"], pill["data-detail-when"], "the chip and the pill are one adjustment"
  end

  test "a day with nothing running has a chip that cannot be tapped" do
    seed_today(minutes_ago: 3)

    get day_path(Current.today)

    chip = css_select("button.phone-chip").first
    assert chip["hidden"]
    assert_nil chip["data-detail-name"]
    assert_nil chip["data-action"]
  end

  private

  # A day that is still happening, with the loop still talking.
  def seed_today(minutes_ago: 3)
    midnight = Current.today.in_time_zone("UTC").beginning_of_day
    now = Time.current
    rows = []
    at = midnight
    while at <= now - minutes_ago.minutes
      rows << { measured_at: at, value_mgdl: 126, day: Current.today, source_uid: "t-#{at.to_i}" }
      at += 5.minutes
    end
    GlucoseReading.import(rows)
    Treatment.import([ { occurred_at: midnight + 1.hour, day: Current.today, kind: "bolus",
                         insulin: 4.0, source_uid: "tb-1" } ])
    OnBoardSample.import([ { sampled_at: now - minutes_ago.minutes, day: Current.today,
                             iob: 4.2, cob: 18.0, source_uid: "tds-1" } ])
    DayStat.recompute(Current.today, user: @user)
  end
end
