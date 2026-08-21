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
    points = trace([ reading(0, 40), reading(5, 60), reading(10, 120),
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
end
