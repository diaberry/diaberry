require "test_helper"

class Charts::DayTraceTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)
  LOW = 70.0
  HIGH = 180.0

  setup { @midnight = DAY.in_time_zone("UTC").beginning_of_day }

  def reading(minute, value)
    GlucoseReading.new(measured_at: @midnight + minute.minutes, value_mgdl: value, day: DAY)
  end

  def trace(readings, units: "mmol")
    Charts::DayTrace.new(readings, low: LOW, high: HIGH, units: units, timezone: "UTC")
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

# The band is the person's own range and nothing else: it followed a temp
# target's ceiling for a while (SPEC §8.3.5), and a step with a dashed edge in
# the middle of the plot was worse to read than the thing it was correcting for.
class Charts::DayTraceBandTest < Charts::DayTraceTest
  test "the band is one rectangle from the top of the range to the bottom" do
    subject = trace([])

    assert_equal subject.y(HIGH), subject.band_y
    assert_in_delta subject.y(LOW) - subject.y(HIGH), subject.band_height, 0.05
  end

  # The trace has nothing to say about what the loop was told to aim at, and no
  # way to be told: the adjustments are the lane's, under the plot.
  test "the trace takes no targets" do
    assert_not_includes Charts::DayTrace.instance_method(:initialize).parameters.map(&:last),
                        :targets
    assert_not_respond_to trace([]), :band_segments
  end
end
