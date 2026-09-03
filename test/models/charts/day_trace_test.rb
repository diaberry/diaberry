require "test_helper"

class Charts::DayTraceTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)
  LOW = 70.0
  HIGH = 180.0

  setup { @midnight = DAY.in_time_zone("UTC").beginning_of_day }

  def reading(minute, value)
    GlucoseReading.new(measured_at: @midnight + minute.minutes, value_mgdl: value, day: DAY)
  end

  def trace(readings, units: "mmol", targets: [])
    Charts::DayTrace.new(readings, low: LOW, high: HIGH, units: units, timezone: "UTC",
                         targets: targets)
  end

  def target_run(from, to, mgdl)
    Charts::AdjustmentLane::TargetRun.new(start_min: from, end_min: to, target_mgdl: mgdl)
  end

  test "a reading lands at its own minute and value" do
    point = trace([ reading(720, 126) ]).points.sole

    assert_equal Charts::DayGeometry.x(720), point.x
    assert_equal 720, point.minute
    assert_equal 126, point.value_mgdl
  end

  test "the vertical scale runs from 2.6 to 18 mmol between the plot edges" do
    subject = trace([])

    assert_in_delta Charts::DayTrace::TOP, subject.y(Charts::DayTrace::V_MAX_MGDL), 0.05
    assert_in_delta Charts::DayTrace::BOTTOM, subject.y(Charts::DayTrace::V_MIN_MGDL), 0.05
    # halfway up the scale is halfway down the plot
    middle = (Charts::DayTrace::V_MIN_MGDL + Charts::DayTrace::V_MAX_MGDL) / 2
    assert_in_delta (Charts::DayTrace::TOP + Charts::DayTrace::BOTTOM) / 2.0, subject.y(middle), 0.1
  end

  test "a higher reading sits higher up the chart" do
    subject = trace([])

    assert_operator subject.y(300), :<, subject.y(120)
    assert_operator subject.y(120), :<, subject.y(60)
  end

  test "readings beyond the scale clamp to the plot rather than escaping it" do
    subject = trace([])

    assert_equal Charts::DayTrace::TOP, subject.y(600)
    assert_equal Charts::DayTrace::BOTTOM, subject.y(20)
  end

  test "each dot is coloured by its own bucket" do
    # 300 mg/dL rather than higher: past 18 mmol/L a reading is a caret at the
    # edge, not a dot, so it would not be in `points` to be coloured.
    points = trace([ reading(0, 50), reading(5, 60), reading(10, 120),
                     reading(15, 200), reading(20, 300) ]).points

    assert_equal Glucose::Buckets::KEYS.map { Glucose::Buckets.fill(it) },
                 points.map(&:fill)
  end

  test "the white band spans the target range" do
    subject = trace([])

    assert_equal subject.y(HIGH), subject.band_y
    assert_in_delta subject.y(LOW) - subject.y(HIGH), subject.band_height, 0.05
    assert_operator subject.band_height, :>, 0
  end

  test "guides sit at the range edges and the very-high line, labelled in the reader's unit" do
    mmol = trace([]).guide_lines
    assert_equal [ "3.9", "10.0", "13.9" ], mmol.map { it[:label] }

    mgdl = trace([], units: "mgdl").guide_lines
    assert_equal [ "70", "180", "250" ], mgdl.map { it[:label] }
  end

  test "the band moves when the range does" do
    narrow = Charts::DayTrace.new([], low: 90.0, high: 160.0, units: "mmol", timezone: "UTC")
    wide = trace([])

    assert_operator narrow.band_height, :<, wide.band_height
  end

  test "the day is read in the user's own timezone" do
    # 22:30 UTC is 00:30 the next day in Oslo
    subject = Charts::DayTrace.new([ reading(1350, 120) ], low: LOW, high: HIGH,
                                   units: "mmol", timezone: "Europe/Oslo")

    assert_equal 30, subject.points.sole.minute
  end

  test "samples carry only the minute and the value" do
    assert_equal [ [ 720, 126 ], [ 725, 130 ] ],
                 trace([ reading(720, 126), reading(725, 130) ]).samples
  end

  test "the legend is the five buckets, low to high" do
    assert_equal 5, trace([]).legend_dots.length
  end

  # ---- today's now-pill (SPEC §8.3) ------------------------------------

  test "the now pill carries the value and no age under six minutes" do
    travel_to NOW
    trace = trace_ending(NOW - 3.minutes, 126)

    pill = trace.now_pill

    assert_equal "7.0", pill.value
    assert_nil pill.qualifier
    assert_not pill.age_leads
    assert_equal 3, trace.age_minutes
    assert_not trace.stale?
  ensure
    travel_back
  end

  test "the age joins from six minutes" do
    travel_to NOW
    trace = trace_ending(NOW - 8.minutes, 126)

    assert_equal "8 min ago", trace.now_pill.qualifier
    assert_not trace.now_pill.age_leads
  ensure
    travel_back
  end

  test "from fifteen minutes the age leads and the value greys" do
    travel_to NOW
    trace = trace_ending(NOW - 18.minutes, 126)

    pill = trace.now_pill

    assert_equal "18 min ago", pill.qualifier
    assert pill.age_leads
    assert_equal "var(--ink-400)", pill.fill
    assert_predicate trace, :stale?
  ensure
    travel_back
  end

  test "HIGH above the sensor ceiling" do
    travel_to NOW
    trace = trace_ending(NOW - 2.minutes, 410)

    pill = trace.now_pill

    assert_equal "HIGH", pill.value
    assert_equal "above 22.2 mmol/L", pill.qualifier
  ensure
    travel_back
  end

  test "a past day has no pill" do
    travel_to NOW
    trace = trace_ending(NOW - 2.days, 126)

    assert_nil trace.now_pill
  ensure
    travel_back
  end

  # ---- the axis ends (SPEC §8.3.1) --------------------------------------

  test "a reading above 18 mmol is a caret, not a pinned point" do
    trace = Charts::DayTrace.new(
      [ reading_at(60, 126), reading_at(120, 340), reading_at(180, 40) ],
      low: 70.0, high: 180.0, units: "mmol", timezone: "UTC"
    )

    assert_equal 1, trace.points.length, "only the reading inside the scale is plotted"
    assert_equal 2, trace.carets.length

    top = trace.carets.find { it[:edge] == :top }
    bottom = trace.carets.find { it[:edge] == :bottom }

    assert_in_delta Charts::DayGeometry.x(120), top[:x], 0.001
    assert_in_delta Charts::DayGeometry.x(180), bottom[:x], 0.001
    assert_equal Glucose::Buckets.fill(:vhigh), top[:fill]
    assert_equal Glucose::Buckets.fill(:vlow), bottom[:fill]
  end

  test "the top label becomes 18+ only when a caret exists" do
    inside = Charts::DayTrace.new([ reading_at(60, 126) ], low: 70.0, high: 180.0,
                                  units: "mmol", timezone: "UTC")
    assert_empty inside.carets
    assert_nil inside.axis_top_label

    over = Charts::DayTrace.new([ reading_at(60, 340) ], low: 70.0, high: 180.0,
                                units: "mmol", timezone: "UTC")
    assert_equal "18+", over.axis_top_label

    mgdl = Charts::DayTrace.new([ reading_at(60, 340) ], low: 70.0, high: 180.0,
                                units: "mgdl", timezone: "UTC")
    assert_equal "324+", mgdl.axis_top_label
  end

  private

  def reading_at(minute, value_mgdl)
    day = Date.new(2026, 8, 20)
    GlucoseReading.new(measured_at: day.in_time_zone("UTC").beginning_of_day + minute.minutes,
                       value_mgdl: value_mgdl, day: day)
  end

  NOW = Time.utc(2026, 8, 21, 14, 30)

  # The marker is what says "this day is still happening", so it is what says
  # whether there is a pill at all.
  def trace_ending(at, value_mgdl)
    readings = [ GlucoseReading.new(measured_at: at, value_mgdl: value_mgdl, day: at.to_date) ]
    marker = Charts::NowMarker.new(at.to_date, today: NOW.to_date, timezone: "UTC")
    Charts::DayTrace.new(readings, low: 70.0, high: 180.0, units: "mmol",
                         timezone: "UTC", marker: marker)
  end
end

# The target band follows a temp target (SPEC §8.3.5). An hour spent at 9
# mmol/L during a walk you set an 8.0 target for is not a drift towards high:
# it is the number you asked for, and the band is the one thing on this chart
# that answers "was I in range".
class Charts::DayTraceBandTest < Charts::DayTraceTest
  test "a day with no adjustments draws the one band it always drew" do
    band = trace([]).band_segments.sole

    assert_equal Charts::DayGeometry.x(0), band.x
    assert_in_delta Charts::DayGeometry.x(1440) - Charts::DayGeometry.x(0), band.width, 0.1
    assert_equal trace([]).band_y, band.y
    assert_equal trace([]).band_height, band.height
    assert_not band.moved?
    assert_empty trace([]).band_edges
  end

  test "a temp target lifts the ceiling for its own hours and drops it back" do
    # 8.0 mmol/L for an hour from 10:00, against a 70-180 range.
    subject = trace([], targets: [ target_run(600, 660, 144) ])
    before, during, after = subject.band_segments

    assert_equal 3, subject.band_segments.length
    assert_equal [ false, true, false ], subject.band_segments.map(&:moved?)

    assert_equal subject.band_y, before.y
    assert_equal subject.band_y, after.y
    # 144 + half of (180 - 70) = 199 mg/dL, which is above the range's own top.
    assert_equal subject.y(199), during.y
    assert_operator during.y, :<, before.y, "a raised ceiling sits higher on the chart"
    # The floor never moves.
    assert_in_delta subject.y(LOW), during.y + during.height, 0.05
  end

  test "the moved run starts and ends on the minutes the adjustment did" do
    during = trace([], targets: [ target_run(600, 660, 144) ]).band_segments.second

    assert_equal Charts::DayGeometry.x(600), during.x
    assert_in_delta Charts::DayGeometry.x(660) - Charts::DayGeometry.x(600), during.width, 0.1
  end

  test "only a moved run gets an edge along its top" do
    edge = trace([], targets: [ target_run(600, 660, 144) ]).band_edges.sole

    assert_equal Charts::DayGeometry.x(600), edge[:x1]
    assert_in_delta Charts::DayGeometry.x(660), edge[:x2], 0.1
    assert_equal trace([], targets: [ target_run(600, 660, 144) ]).y(199), edge[:y]
  end

  test "a low temp target narrows the band from the top" do
    # 3.0 mmol/L, an eating-soon target: 54 + half of (180 - 70) = 109, well
    # under the range's own 180, so the band closes down rather than opening up.
    subject = trace([], targets: [ target_run(600, 660, 54) ])
    during = subject.band_segments.second

    assert during.moved?
    assert_equal subject.y(109), during.y
    assert_operator during.y, :>, subject.band_y, "a lowered ceiling sits lower on the chart"
    assert_operator during.height, :>, 0
  end

  test "a ceiling that would drop through the floor is held off it" do
    # A narrow 70-100 range leaves only 15 mg/dL of half-width, so a target at
    # the bottom of it would put the ceiling under the floor. It is held 1.5
    # mmol/L above instead, and the band stays a band.
    narrow = Charts::DayTrace.new([], low: 70.0, high: 100.0, units: "mmol", timezone: "UTC",
                                  targets: [ target_run(600, 660, 70) ])
    during = narrow.band_segments.second

    assert during.moved?
    assert_operator during.height, :>, 0
    assert_in_delta narrow.y(70.0 + Charts::DayTrace::MIN_CEILING_GAP_MGDL), during.y, 0.05
  end

  test "the run that started latest is the one in force" do
    subject = trace([], targets: [ target_run(600, 720, 144), target_run(630, 690, 108) ])

    # 00:00, the first target, the second on top of it, the first again, then
    # back to the range's own ceiling.
    assert_equal [ false, true, true, true, false ], subject.band_segments.map(&:moved?)
    assert_equal subject.y(163), subject.band_segments.third.y
  end

  test "a run reaching the end of the day leaves no segment after it" do
    subject = trace([], targets: [ target_run(600, 1440, 144) ])

    assert_equal 2, subject.band_segments.length
    assert subject.band_segments.last.moved?
    assert_in_delta Charts::DayGeometry.x(1440),
                    subject.band_segments.last.x + subject.band_segments.last.width, 0.1
  end
end
