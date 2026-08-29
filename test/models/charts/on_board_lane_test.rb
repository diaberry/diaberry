require "test_helper"

class Charts::OnBoardLaneTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)
  STEP = Charts::OnBoardLane::STEP_MIN
  GAP = Charts::OnBoardLane::GAP_MIN
  BASELINE = Charts::OnBoardLane::BASELINE
  TOP = Charts::OnBoardLane::TOP

  def midnight = DAY.in_time_zone("UTC").beginning_of_day

  # The pluck shape the lane reads: [sampled_at, iob, cob].
  def sample(minute, iob, cob = nil) = [ midnight + minute.minutes, iob, cob ]

  # A sample every five minutes from `from` to `to`, the loop's own cadence.
  def steady(from, to, iob: 1.0, cob: nil)
    (from..to).step(STEP).map { sample(it, iob.respond_to?(:call) ? iob.call(it) : iob, cob) }
  end

  def lane(rows, carbs: true)
    Charts::OnBoardLane.new(DAY, timezone: "UTC", samples: rows, carbs: carbs)
  end

  def ys_of(path) = path.scan(/[ML] [\d.-]+ ([\d.-]+)/).flatten.map(&:to_f)

  test "the title says what is drawn" do
    assert_equal "Insulin & carbs on board", lane([]).title
    assert_equal "Insulin on board", lane([], carbs: false).title
  end

  test "it samples the whole day on a fixed grid" do
    samples = lane(steady(0, 1440)).samples

    assert_equal 0, samples.first[0]
    assert_equal Charts::DayGeometry::MINUTES, samples.last[0]
    assert_equal STEP, samples[1][0] - samples[0][0]
  end

  # ---- resampling ------------------------------------------------------

  test "each grid minute takes the nearest sample the loop reported" do
    drawn = lane([ sample(298, 2.0), sample(303, 5.0), sample(600, 1.0) ])

    at_300 = drawn.samples.find { it.first == 300 }
    # 303 is three minutes away, 298 is two — the nearer one wins.
    assert_in_delta 2.0, at_300[1], 0.0001
  end

  test "a grid minute with nothing within fifteen minutes is left empty" do
    drawn = lane([ sample(600, 3.0) ])

    assert_in_delta 3.0, drawn.samples.find { it.first == 600 }[1], 0.0001
    assert_in_delta 3.0, drawn.samples.find { it.first == 615 }[1], 0.0001
    assert_nil drawn.samples.find { it.first == 620 }[1]
    assert_nil drawn.samples.first[1]
  end

  test "values are rounded the way the scrub reads them" do
    drawn = lane([ sample(600, 1.23456, 41.789) ])
    at_600 = drawn.samples.find { it.first == 600 }

    assert_in_delta 1.235, at_600[1], 0.00001
    assert_in_delta 41.79, at_600[2], 0.00001
  end

  # ---- the shared zero line --------------------------------------------

  test "with nothing negative the zero line sits on the baseline" do
    drawn = lane(steady(0, 1440, iob: 2.0))

    assert_equal BASELINE.to_f, drawn.zero_y
    assert_equal 0.0, drawn.insulin_bottom
  end

  # The geometry of a day the loop never went into debt on is exactly what it
  # was before these numbers arrived — the scale is the ceiling, from zero.
  test "a positive-only day is drawn exactly as it was before" do
    drawn = lane(steady(0, 1440, iob: ->(minute) { minute == 600 ? 7.5 : 1.0 }))

    assert_equal 8.0, drawn.insulin_top
    peak_y = (BASELINE - (7.5 / 8.0) * Charts::OnBoardLane::FULL_HEIGHT).round(1)
    assert_includes drawn.insulin_path, "#{Charts::DayGeometry.x(600)} #{peak_y}"
  end

  test "a negative stretch moves the zero line up and is drawn below it" do
    drawn = lane(steady(0, 1440, iob: ->(minute) { minute < 300 ? -0.7 : 2.0 }))

    assert_equal(-1.0, drawn.insulin_bottom)
    assert_operator drawn.zero_y, :<, BASELINE

    below = ys_of(drawn.insulin_path).max
    assert_operator below, :>, drawn.zero_y, "insulin debt is drawn under the zero line"
  end

  test "a curve never leaves its plot, negatives included" do
    drawn = lane(steady(0, 1440, iob: ->(minute) { minute < 300 ? -1.2 : 11.4 }, cob: 140.0))

    ys = ys_of("#{drawn.insulin_path} #{drawn.carb_path}")

    assert_operator ys.min, :>=, TOP
    assert_operator ys.max, :<=, BASELINE
  end

  test "carbs keep their own ceiling but grow from the shared zero line" do
    quiet = lane(steady(0, 1440, iob: 0.2, cob: 3.0))
    assert_equal Charts::OnBoardLane::MIN_CARB_SCALE, quiet.carb_scale

    busy = lane(steady(0, 1440, iob: 7.5, cob: 82.0))
    assert_equal 90.0, busy.carb_scale
  end

  test "the carb tint closes on the zero line, not on the floor" do
    drawn = lane(steady(0, 1440, iob: ->(minute) { minute < 300 ? -0.7 : 2.0 }, cob: 40.0))

    assert_operator drawn.zero_y, :<, BASELINE
    assert_match(/L #{Charts::DayGeometry.x(0)} #{drawn.zero_y} Z\z/, drawn.carb_fill_path)
    assert_not_includes drawn.carb_fill_path, "L #{Charts::DayGeometry.x(0)} #{BASELINE} Z"
  end

  # ---- gaps ------------------------------------------------------------

  test "a silence in the middle of the day breaks the path in two" do
    rows = steady(0, 400) + steady(800, 1440)
    drawn = lane(rows)

    assert_equal 2, drawn.insulin_path.scan(/M /).length,
                 "a silent stretch is a break, not a straight line across it"
    assert_nil drawn.samples.find { it.first == 600 }[1]
  end

  # Every subpath is a line or it is not drawn: an `M` is always followed by at
  # least one `L`, never by another `M`. A single point is not a line.
  test "no subpath is ever a lone point" do
    rows = steady(0, 400) + [ sample(700, 5.0) ] + steady(1000, 1440)
    drawn = lane(rows)

    assert_not_empty drawn.insulin_path
    assert_no_match(/M [\d.]+ [\d.-]+ M /, drawn.insulin_path)
    drawn.insulin_path.split(/(?=M )/).each do |subpath|
      assert_includes subpath, " L ", "#{subpath.strip.inspect} is a point, not a line"
    end
  end

  test "the carb tint breaks at a gap too" do
    rows = steady(0, 400, cob: 20.0) + steady(800, 1440, cob: 20.0)

    assert_equal 2, lane(rows).carb_fill_path.scan(/Z/).length
  end

  # ---- what gets drawn at all ------------------------------------------

  test "a day the loop said nothing about draws no lane" do
    assert_not lane([]).any?
    assert_equal "", lane([]).insulin_path
    assert_equal "", lane([]).carb_fill_path
  end

  test "any? asks about insulin, not about carbs" do
    assert lane([ sample(600, -0.4) ]).any?, "a negative reading is still a reading"
    assert lane([ sample(600, 0.0) ]).any?, "zero on board is something the loop said"
  end

  test "with carbs off it still draws insulin" do
    drawn = lane(steady(0, 1440, iob: 4.0, cob: 40.0), carbs: false)

    assert drawn.any?
    assert_not drawn.carbs?
    assert_not_equal "", drawn.insulin_path
  end

  test "a nil cob does not read as zero grams" do
    drawn = lane(steady(0, 1440, iob: 2.0))

    assert_nil drawn.samples.find { it.first == 600 }[2]
    assert_equal "", drawn.carb_path
  end

  # ---- the day before, and the etag ------------------------------------

  # Midnight needs a neighbour, and its nearest is last night's last sample.
  test "the tail of the day before feeds minute zero" do
    OnBoardSample.import([
      { sampled_at: midnight - 4.minutes, day: DAY - 1, iob: 3.5, source_uid: "last-night" },
      # Older than the gap the lane would draw across, so it must not reach.
      { sampled_at: midnight - 3.hours, day: DAY - 1, iob: 9.9, source_uid: "evening" }
    ])

    drawn = Charts::OnBoardLane.new(DAY, timezone: "UTC")

    assert_in_delta 3.5, drawn.samples.first[1], 0.0001
  end

  test "the etag moves when a sample lands and stands still when nothing changes" do
    OnBoardSample.import([
      { sampled_at: midnight + 600.minutes, day: DAY, iob: 1.0, source_uid: "a" }
    ])
    before = Charts::OnBoardLane.new(DAY, timezone: "UTC").etag

    # A re-sync that re-upserts the same document changes nothing.
    OnBoardSample.import([
      { sampled_at: midnight + 600.minutes, day: DAY, iob: 1.0, source_uid: "a" }
    ])
    assert_equal before, Charts::OnBoardLane.new(DAY, timezone: "UTC").etag

    OnBoardSample.import([
      { sampled_at: midnight + 605.minutes, day: DAY, iob: 1.1, source_uid: "b" }
    ])
    assert_not_equal before, Charts::OnBoardLane.new(DAY, timezone: "UTC").etag
  end

  test "a day with no samples has an etag of its own" do
    assert_equal [ 0, nil ], Charts::OnBoardLane.new(DAY, timezone: "UTC").etag
  end

  test "now_values drops halves at zero" do
    now = Time.utc(2026, 8, 21, 14, 30)
    travel_to now
    marker = Charts::NowMarker.new(now.to_date, today: now.to_date, timezone: "UTC")

    lane = ->(iob, cob) do
      Charts::OnBoardLane.new(now.to_date, timezone: "UTC", marker: marker,
                              samples: [ [ now - 3.minutes, iob, cob ] ])
    end

    assert_equal({ iob: 4.2, cob: 18.0 }, lane.call(4.2, 18.0).now_values)
    assert_equal({ iob: 4.2, cob: nil }, lane.call(4.2, 0.0).now_values)
    assert_equal({ iob: nil, cob: 18.0 }, lane.call(-0.4, 18.0).now_values)
    assert_equal({ iob: nil, cob: nil }, lane.call(0.0, 0.0).now_values)

    # Nothing recent enough to be "now".
    old = Charts::OnBoardLane.new(now.to_date, timezone: "UTC", marker: marker,
                                  samples: [ [ now - 40.minutes, 4.2, 18.0 ] ])
    assert_equal({ iob: nil, cob: nil }, old.now_values)
  ensure
    travel_back
  end

  test "a past day has no now values" do
    day = Date.new(2026, 8, 20)
    marker = Charts::NowMarker.new(day, today: Date.new(2026, 8, 21), timezone: "UTC")
    lane = Charts::OnBoardLane.new(day, timezone: "UTC", marker: marker,
                                   samples: [ [ day.in_time_zone("UTC").noon, 4.2, 18.0 ] ])

    assert_equal({ iob: nil, cob: nil }, lane.now_values)
  end

  test "IOB has a four-unit floor" do
    day = Date.new(2026, 8, 20)
    midnight = day.in_time_zone("UTC").beginning_of_day

    quiet = Charts::OnBoardLane.new(day, timezone: "UTC",
                                    samples: [ [ midnight + 1.hour, 0.8, 0.0 ] ])
    assert_in_delta 4.0, quiet.insulin_top, 0.001

    busy = Charts::OnBoardLane.new(day, timezone: "UTC",
                                   samples: [ [ midnight + 1.hour, 6.3, 0.0 ] ])
    assert_in_delta 7.0, busy.insulin_top, 0.001
  end

  test "COB has a sixty-gram floor" do
    day = Date.new(2026, 8, 20)
    midnight = day.in_time_zone("UTC").beginning_of_day

    quiet = Charts::OnBoardLane.new(day, timezone: "UTC",
                                    samples: [ [ midnight + 1.hour, 1.0, 12.0 ] ])
    assert_in_delta 60.0, quiet.carb_scale, 0.001

    busy = Charts::OnBoardLane.new(day, timezone: "UTC",
                                   samples: [ [ midnight + 1.hour, 1.0, 84.0 ] ])
    assert_in_delta 90.0, busy.carb_scale, 0.001
  end
end
