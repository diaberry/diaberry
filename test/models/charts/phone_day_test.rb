require "test_helper"

# The numbers behind the day view's phone drawing (SPEC §8.3.7): how much of
# the day is drawn, where things sit in it, and what the big number says.
class Charts::PhoneDayTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 20)
  OSLO = "Europe/Oslo".freeze
  LOW = 70.0
  HIGH = 180.0

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
  end

  # Everything the page hands the phone drawing, built the way the controller
  # builds it. `now:` makes the date today; without it the date is long over.
  def phone(date: DAY, now: nil, timeline: Zones::Timeline.single("UTC"), readings: [], onboard_rows: [],
            carbs: true, profile: nil, temp_basals: [], doses: [], average: nil, stale: false)
    day = timeline.day(date)
    marker = Charts::NowMarker.new(date, today: now ? date : date + 1, zones: timeline,
                                         now: now || day.last, day: day)
    trace = Charts::DayTrace.new(readings.map { |minute, value| reading(day, date, minute, value) },
                                 low: LOW, high: HIGH, units: "mmol", zones: timeline, marker: marker, day: day)
    Charts::PhoneDay.new(
      day: day, marker: marker, trace: trace, stale: stale, average_mgdl: average,
      onboard: Charts::OnBoardLane.new(date, zones: timeline, carbs: carbs, marker: marker,
                                             samples: onboard_rows.map { |minute, iob, cob| [ day.first + minute.minutes, iob, cob ] }),
      basal: Charts::BasalPath.new(date, zones: timeline, profile: profile, temp_basals: temp_basals, real_length: true),
      bolus: Charts::BolusBars.new(doses.map { |minute, units, automatic| dose(day, date, minute, units, automatic) },
                                   zones: timeline, day: day),
      adjust: Charts::AdjustmentLane.new(date, zones: timeline, rows: [], units: "mmol", marker: marker)
    )
  end

  def reading(day, date, minute, value)
    GlucoseReading.new(measured_at: day.first + minute.minutes, value_mgdl: value, day: date)
  end

  def dose(day, date, minute, units, automatic = false)
    Treatment.new(occurred_at: day.first + minute.minutes, day: date, kind: automatic ? "smb" : "bolus",
                  insulin: units, label: "Meal Bolus", automatic: automatic)
  end

  # Today at a given minute, on an ordinary UTC day.
  def at(minute) = DAY.in_time_zone("UTC").beginning_of_day + minute.minutes

  def every_five(from, to, value = 126) = (from..to).step(5).map { [ it, value ] }

  # ---- the window ---------------------------------------------------------------

  test "a day that is over is drawn whole" do
    assert_equal 1440, phone.window
    assert_not phone.today?
    assert_equal 1440, phone.clip
  end

  # The next three-hour mark after now, never under six hours, never past the
  # end of the day (SPEC §8.3.7).
  test "today is drawn up to the next three-hour mark, six hours at the least" do
    {
      0 => 360, 120 => 360, 359 => 360,
      360 => 540, 539 => 540, 540 => 720, 1079 => 1080,
      1080 => 1260, 1259 => 1260, 1260 => 1440, 1439 => 1440
    }.each do |cut, expected|
      subject = phone(now: at(cut))

      assert_equal cut, subject.cut
      assert_equal expected, subject.window, "at minute #{cut}"
      assert_operator subject.window, :>, subject.cut, "the newest reading is never on the right edge, at #{cut}"
      assert_equal cut, subject.clip
    end
  end

  test "the day the clocks went forward is drawn at 23 hours, today included" do
    oslo = Zones::Timeline.single(OSLO)
    spring = Date.new(2026, 3, 29)

    assert_equal 1380, phone(date: spring, timeline: oslo).window
    # 06:00 UTC is 08:00 in Oslo that day: 420 minutes in, where an ordinary day would stop at 540.
    today = phone(date: spring, timeline: oslo, now: Time.utc(2026, 3, 29, 6))
    assert_equal 1380, today.window
    assert_equal 420, today.cut
  end

  test "the day the clocks went back is drawn at 25 hours, today included" do
    oslo = Zones::Timeline.single(OSLO)
    autumn = Date.new(2026, 10, 25)

    assert_equal 1500, phone(date: autumn, timeline: oslo).window
    assert_equal 1500, phone(date: autumn, timeline: oslo, now: Time.utc(2026, 10, 25, 3)).window
  end

  test "a flight day is drawn whole, today included, with its badge where it fell" do
    tokyo = timeline_with_trip("Asia/Tokyo", "2026-01-10 15:00", "2026-01-20 00:00")
    flight = Date.new(2026, 1, 10)
    subject = phone(date: flight, timeline: tokyo)

    assert_equal 960, subject.window
    assert_in_delta 43.75, subject.jump_percent, 0.01
    assert_equal 960, phone(date: flight, timeline: tokyo, now: Time.utc(2026, 1, 10, 5)).window
  end

  # One offset from end to end is an ordinary day, so a whole day spent on a
  # trip's clock is drawn "so far", and its now is the trip city's.
  test "a whole day on a trip's clock follows the ordinary rule, in that city's time" do
    tokyo = timeline_with_trip("Asia/Tokyo", "2026-01-10 15:00", "2026-01-20 00:00")
    # 01:00 UTC is 10:00 in Tokyo.
    subject = phone(date: Date.new(2026, 1, 15), timeline: tokyo, now: Time.utc(2026, 1, 15, 1))

    assert_equal "Tokyo", subject.day.trip_city
    assert_equal 600, subject.cut
    assert_equal 720, subject.window
  end

  test "percent is a share of the window, on a 23, 24 and 25 hour day alike" do
    oslo = Zones::Timeline.single(OSLO)

    assert_equal 50.0, phone.percent(720)
    assert_equal 50.0, phone(date: Date.new(2026, 3, 29), timeline: oslo).percent(690)
    assert_equal 50.0, phone(date: Date.new(2026, 10, 25), timeline: oslo).percent(750)
    assert_equal 100.0, phone.percent(1440)
    assert_equal 50.0, phone(now: at(300)).percent(180), "a 360-minute window: 180 is halfway"
  end

  # ---- the axis -----------------------------------------------------------------

  test "an ordinary day is labelled every six hours, from Clock" do
    subject = phone

    assert_equal [ "12 am", "6 am", "12 pm", "6 pm" ], subject.ticks.map(&:label)
    assert_equal [ 0.0, 25.0, 50.0, 75.0 ], subject.ticks.map(&:percent)
    assert_equal [ 25.0, 50.0, 75.0 ], subject.grid, "no hairline on the left edge"
  end

  test "today's labels are every three hours until they would touch" do
    assert_equal [ "12 am", "3 am", "6 am" ], phone(now: at(400)).ticks.map(&:label)
    assert_equal [ "12 am", "3 am" ], phone(now: at(100)).ticks.map(&:label)
    assert_equal [ "12 am", "3 am", "6 am", "9 am", "12 pm" ], phone(now: at(800)).ticks.map(&:label)
    # A window of 21 hours is 42px between labels 31px wide, the first of them
    # flush with the edge: they would touch, so every second one goes.
    assert_equal [ "12 am", "6 am", "12 pm", "6 pm" ], phone(now: at(1100)).ticks.map(&:label)
    assert_equal [ "12 am", "6 am", "12 pm", "6 pm" ], phone(now: at(1300)).ticks.map(&:label)
  end

  # "00:00" and "03:00" are 34px wide each, and a window of 21 hours puts 42px
  # between them on the narrowest phone.
  test "wider labels need more room, and the ones that stay are evenly spaced" do
    @user.update!(clock: "24h")
    subject = phone(now: at(1100))

    assert_equal [ "00:00", "06:00", "12:00", "18:00" ], subject.ticks.map(&:label)
    gaps = subject.ticks.each_cons(2).map { |a, b| b.minute - a.minute }
    assert_equal 1, gaps.uniq.length, "evenly spaced"
  end

  test "the labels follow the account's clock" do
    @user.update!(clock: "24h")

    assert_equal [ "00:00", "06:00", "12:00", "18:00" ], phone.ticks.map(&:label)
  end

  test "the first label starts at the edge and the others are centred" do
    assert_equal %w[start middle middle middle], phone.ticks.map(&:anchor)
  end

  test "a day the clock changed on takes its own ticks, with the date marks" do
    oslo = Zones::Timeline.single(OSLO)
    spring = phone(date: Date.new(2026, 3, 29), timeline: oslo)

    # Eight labels on a day 23 hours long are 38px apart: every second one stays.
    kept = spring.day.ticks.each_slice(2).map(&:first)
    assert_equal kept.map(&:label), spring.ticks.map(&:label)
    assert_equal kept.map { spring.percent(it.elapsed) }, spring.ticks.map(&:percent)
    assert spring.ticks.all? { it.sup.nil? }, "summer time moves no date"

    west = timeline_with_trip("America/New_York", "2026-01-01 21:00", "2026-01-08 00:00", at_home: "Europe/London")
    flight = phone(date: Date.new(2026, 1, 2), timeline: west)
    assert_includes flight.ticks.map(&:sup), "−1"
    assert flight.ticks.any?(&:sup_title)
    assert_operator flight.ticks.length, :<, flight.day.ticks.length
  end

  # ---- glucose ------------------------------------------------------------------

  test "the scale is the fixed 2.6 to 18 mmol/L, with air at both ends" do
    subject = phone

    assert_equal 4.0, subject.y_percent(Charts::DayTrace::V_MAX_MGDL)
    assert_equal 96.0, subject.y_percent(Charts::DayTrace::V_MIN_MGDL)
    assert_equal 4.0, subject.y_percent(900), "off the top stays on the plot"
    assert_equal 96.0, subject.y_percent(10)
    assert_operator subject.y_percent(200), :<, subject.y_percent(100), "higher is further up"
  end

  test "guides sit at the range edges, labelled in the reader's unit" do
    subject = phone

    assert_equal [ "3.9", "10.0" ], subject.guides.map(&:label), "the person's own two lines; very high is fixed and has none"
    assert_equal "3.9 to 10.0", subject.range_label, "said in the heading, since the plot carries no numbers"
    assert_equal subject.y_percent(LOW), subject.guides.first.y
    assert_equal subject.y_percent(HIGH), subject.band_top
    assert_in_delta subject.y_percent(LOW) - subject.y_percent(HIGH), subject.band_height, 0.01
  end

  test "every reading is a dot where neighbours are three pixels apart or more" do
    short = phone(now: at(120), readings: every_five(0, 120))

    assert_equal 25, short.dots.length, "a six-hour window has room for all of them"
    assert_equal 0.0, short.dots.first.x
    assert_equal 33.33, short.dots.last.x
  end

  test "a whole day of five-minute readings is thinned to every third" do
    subject = phone(readings: every_five(0, 1435))

    assert_equal 96, subject.dots.length
    assert_equal 288, subject.readings.length, "the finger can land on any reading, drawn or not"
    assert subject.dots.each_cons(2).all? { |a, b| b.x - a.x >= 1.0 }
  end

  test "a reading off the scale is a caret, and still a reading" do
    subject = phone(readings: [ [ 100, 500 ], [ 200, 30 ], [ 300, 126 ] ])

    assert_equal 1, subject.dots.length
    assert_equal [ :top, :bottom ], subject.carets.map(&:edge)
    assert_equal "18+", subject.axis_top_label
    assert_equal [ [ 100, 500 ], [ 200, 30 ], [ 300, 126 ] ], subject.readings.map { it.first(2) }
  end

  test "a day nothing went past the top of has no label for it" do
    assert_nil phone(readings: [ [ 100, 126 ] ]).axis_top_label
  end

  test "the end ring is on the newest reading of today, grey when it has gone old" do
    fresh = phone(now: at(300), readings: every_five(0, 298 - 3))
    assert_equal Glucose::Buckets.fill(:target), fresh.end_ring.fill

    old = phone(now: at(300), readings: every_five(0, 200))
    assert_equal "var(--ink-300)", old.end_ring.fill

    quiet = phone(now: at(300), readings: every_five(0, 295), stale: true)
    assert_equal "var(--ink-300)", quiet.end_ring.fill

    assert_nil phone(readings: every_five(0, 100)).end_ring, "a finished day has no now"
  end

  # ---- the big number ------------------------------------------------------------

  test "today says Now for a fresh reading, and the number is in its range colour" do
    readout = phone(now: at(300), readings: [ [ 298, 126 ] ]).readout

    assert_equal "7.0", readout.value
    assert_equal "Now", readout.when_text
    assert_equal :target, readout.tone
    assert_not readout.grey
  end

  test "from six minutes the age is said, and from fifteen the number greys" do
    nine = phone(now: at(300), readings: [ [ 291, 126 ] ]).readout
    assert_equal "9 min ago", nine.when_text
    assert_not nine.grey

    twenty = phone(now: at(300), readings: [ [ 280, 126 ] ]).readout
    assert_equal "20 min ago", twenty.when_text
    assert twenty.grey
  end

  test "a quiet loop greys the number whatever the reading's age" do
    assert phone(now: at(300), readings: [ [ 298, 126 ] ], stale: true).readout.grey
  end

  test "a reading at the sensor's ceiling says HIGH and what that means" do
    readout = phone(now: at(300), readings: [ [ 298, 420 ] ]).readout

    assert_equal "HIGH", readout.value
    assert_equal "Now · above 22.2 mmol/L", readout.when_text
    assert_equal :vhigh, readout.tone
  end

  test "a past day says its average, not its last reading" do
    readout = phone(readings: [ [ 1430, 60 ] ], average: 126.0).readout

    assert_equal "7.0", readout.value
    assert_equal "Day average", readout.when_text
    assert_equal :target, readout.tone
  end

  test "a past day with no average yet has a dash, not a zero" do
    readout = phone(readings: [ [ 100, 126 ] ]).readout

    assert_equal "—", readout.value
    assert readout.grey
  end

  test "the number is coloured by its range, or by one of two greys" do
    assert_equal "target", phone(now: at(300), readings: [ [ 298, 126 ] ]).readout.look
    assert_equal "vhigh", phone(now: at(300), readings: [ [ 298, 300 ] ]).readout.look
    assert_equal "stale", phone(now: at(300), readings: [ [ 280, 126 ] ]).readout.look, "old"
    assert_equal "stale", phone(now: at(300), readings: [ [ 298, 126 ] ], stale: true).readout.look, "quiet loop"
    assert_equal "gap", phone(readings: [ [ 100, 126 ] ]).readout.look, "nothing to say"
  end

  # ---- on board -------------------------------------------------------------------

  test "no samples, no on-board plot, as on the desktop" do
    assert_not phone.onboard?
  end

  test "the heading follows carbs counting" do
    assert_equal "On board", phone(onboard_rows: [ [ 0, 1.0, 10.0 ] ]).onboard_title
    assert_equal "Insulin on board", phone(onboard_rows: [ [ 0, 1.0, nil ] ], carbs: false).onboard_title
  end

  test "at rest today the heading is what is on board now, and a past day's is the keys" do
    rows = every_five(0, 295).map { |minute, _| [ minute, 2.94, 14.0 ] }
    today = phone(now: at(300), onboard_rows: rows)
    assert_equal({ iob: "2.9 U", cob: "14 g" }, today.onboard_idle)

    assert_equal({ iob: "IOB", cob: "COB" }, phone(onboard_rows: rows).onboard_idle)
    assert_equal({ iob: "IOB", cob: nil }, phone(onboard_rows: rows, carbs: false).onboard_idle)
  end

  test "a half with nothing on board is left out, and so is a loop that has gone quiet" do
    rows = every_five(0, 295).map { |minute, _| [ minute, 2.0, 0.0 ] }
    assert_equal({ iob: "2.0 U", cob: nil }, phone(now: at(300), onboard_rows: rows).onboard_idle)

    silent = [ [ 0, 2.0, 10.0 ], [ 60, 2.0, 10.0 ] ]
    assert_equal({ iob: nil, cob: nil }, phone(now: at(300), onboard_rows: silent).onboard_idle)
  end

  test "the lines are drawn over the window up to now, and a silence breaks them" do
    rows = every_five(0, 100).map { |minute, _| [ minute, 2.0, 10.0 ] } +
           every_five(200, 280).map { |minute, _| [ minute, 3.0, 10.0 ] }
    subject = phone(now: at(300), onboard_rows: rows)
    paths = subject.onboard_paths

    assert_equal 2, paths[:iob].scan("M").length, "one subpath on each side of the gap"
    xs = paths[:iob].scan(/[ML] ([\d.]+) /).flatten.map(&:to_f)
    assert_equal 0.0, xs.first
    assert_operator xs.max, :<=, (300.0 / 360 * 1000).round(1), "nothing past the line"
    assert_operator paths[:cob_fill], :start_with?, "M"
    assert_match(/Z\z/, paths[:cob_fill])
  end

  test "insulin debt moves zero up off the floor and both lines are measured from it" do
    rows = [ [ 0, -1.2, 10.0 ], [ 5, -0.8, 10.0 ], [ 10, 1.0, 10.0 ] ]
    paths = phone(onboard_rows: rows).onboard_paths

    assert_operator paths[:zero], :<, Charts::PhoneDay::OB_BASE
  end

  test "with carbs off there is no carb line" do
    paths = phone(onboard_rows: [ [ 0, 1.0, nil ], [ 5, 1.5, nil ] ], carbs: false).onboard_paths

    assert_equal "", paths[:cob]
    assert_equal "", paths[:cob_fill]
    assert_not_empty paths[:iob]
  end

  # ---- basal ----------------------------------------------------------------------

  def profile
    @profile ||= BasalProfile.create!(starts_at: at(0) - 30.days, source_uid: "p1",
                                      schedule: [ { "minutes" => 0, "rate" => 0.8 }, { "minutes" => 720, "rate" => 1.2 } ])
  end

  test "units so far add up the schedule to the minute asked for" do
    subject = phone(profile: profile)

    assert_in_delta 8.0, subject.basal_units_until(600), 0.001
    assert_in_delta 9.6 + 1.2, subject.basal_units_until(780), 0.001
    assert_in_delta 0.0, subject.basal_units_until(0), 0.001
  end

  test "the basal heading at rest: the rate now and the units so far, or the day's total" do
    today = phone(now: at(600), profile: profile).basal_idle
    assert_equal "0.80 U/hr", today[:rate]
    assert_equal "8.0 U so far", today[:total]

    past = phone(profile: profile).basal_idle
    assert_nil past[:rate]
    assert_equal "24.0 U delivered", past[:total]
  end

  test "the step line stops at the line for now" do
    subject = phone(now: at(600), profile: profile)
    xs = subject.basal_paths[:step].scan(/[ML] ([\d.]+) /).flatten.map(&:to_f)

    assert_equal 0.0, xs.first
    assert_in_delta 600.0 / 720 * 1000, xs.last, 0.2
    assert_match(/Z\z/, subject.basal_paths[:area])
  end

  # ---- bolus ----------------------------------------------------------------------

  test "a dose is a line as wide as its bar is on the desktop and as tall as its share of the largest" do
    lines = phone(doses: [ [ 100, 4.0, false ], [ 200, 1.0, true ], [ 300, 0.1, false ] ]).bolus_lines

    manual, small, tiny = lines.sort_by(&:minute)
    assert_equal [ 5, 3, 5 ], [ manual.width, small.width, tiny.width ]
    assert_equal 90.0, manual.height
    assert_in_delta 22.5, small.height, 0.01
    assert_equal Charts::PhoneDay::BOLUS_MIN, tiny.height, "a small dose is still a mark"
    assert_equal Charts::BolusBars::AUTO_FILL, small.fill
    assert_in_delta 6.94, manual.x, 0.01
  end

  test "the bolus heading says so far on today, and the total after it" do
    doses = [ [ 100, 4.0, false ], [ 200, 1.0, true ] ]

    assert_equal "5.0 U so far", phone(now: at(300), doses: doses).bolus_idle
    assert_equal "5.0 U", phone(doses: doses).bolus_idle
    assert_equal "no boluses", phone.bolus_idle
  end

  # ---- the adjustments lane ---------------------------------------------------

  def lane_phone(rows, **options)
    day = Zones::Timeline.single("UTC").day(DAY)
    options = { now: at(300) }.merge(options)
    base = phone(**options)
    marker = base.marker
    adjust = Charts::AdjustmentLane.new(DAY, zones: Zones::Timeline.single("UTC"), units: "mmol",
                                             marker: marker,
                                             rows: rows.map { |minute, duration, label| adjustment(day, minute, duration, label) })
    Charts::PhoneDay.new(day: day, marker: marker, trace: base.trace, onboard: base.onboard,
                         basal: base.basal, bolus: base.bolus, adjust: adjust)
  end

  def adjustment(day, minute, duration, label)
    Treatment.new(occurred_at: day.first + minute.minutes, day: DAY, kind: "override", label: label,
                  duration_min: duration&.to_f, indefinite: duration.nil?, source_uid: "a-#{minute}",
                  updated_at: day.first)
  end

  test "a day with no adjustments has no lane at all" do
    assert_not phone.lane?
    assert_empty phone.lane
  end

  test "the lane is over the window, one thirty-pixel row for each stack" do
    subject = lane_phone([ [ 60, 120, "Sleep" ], [ 90, 60, "Walk" ], [ 200, 30, "Short" ] ])

    assert subject.lane?
    assert_equal 360, subject.window
    assert_equal [ 0, 1, 0 ], subject.lane.map(&:row)
    assert_equal 60, subject.lane_height
    assert_in_delta 16.67, subject.lane.first.x, 0.01
    assert_in_delta 8.33, subject.lane.last.width, 0.01, "a short run is a narrow pill; the view widens it to 12px"
  end

  test "a run with no end time reaches the right edge of a day drawn so far" do
    subject = lane_phone([ [ 100, nil, "Cruise" ] ], now: at(400))

    assert_equal 540, subject.window
    assert_in_delta 100.0, subject.lane.sole.x + subject.lane.sole.width, 0.02
  end

  test "what is running is the newest pill covering the line for now, on today only" do
    subject = lane_phone([ [ 100, 400, "Sleep" ], [ 250, 100, "Walk" ] ], now: at(300))

    assert_equal "Walk", subject.running_adjustment
    assert_equal "Walk", subject.running_pill.name
    assert_nil lane_phone([ [ 100, 400, "Sleep" ] ], now: nil).running_pill
  end

  test "the running adjustment is asked about on today and nobody else" do
    assert_nil phone.running_adjustment
    assert_nil phone(now: at(300)).running_adjustment, "nothing is running"
  end

  private

  def home(zone, from = nil)
    { zone: zone, city: ZonePeriod.city_for(zone), from: from && ActiveSupport::TimeZone[zone].parse(from).to_i }
  end

  def timeline_with_trip(zone, arrive, back, at_home: OSLO)
    trip = { zone: zone, city: ZonePeriod.city_for(zone), from: ActiveSupport::TimeZone[zone].parse(arrive).to_i,
             to: ActiveSupport::TimeZone[at_home].parse(back).to_i }
    Zones::Timeline.new(homes: [ home(at_home) ], trips: [ trip ])
  end
end
