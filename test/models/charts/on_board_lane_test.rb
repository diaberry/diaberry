require "test_helper"

class Charts::OnBoardLaneTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)

  def midnight = DAY.in_time_zone("UTC").beginning_of_day

  def row(minute, kind:, insulin: nil, carbs: nil)
    Treatment.new(occurred_at: midnight + minute.minutes, day: DAY, kind: kind,
                  insulin: insulin, carbs: carbs, source_uid: "#{kind}#{minute}")
  end

  def lane(rows, carbs: true)
    Charts::OnBoardLane.new(DAY, timezone: "UTC", treatments: rows, carbs: carbs)
  end

  test "the title says what is drawn" do
    assert_equal "Insulin & carbs on board", lane([]).title
    assert_equal "Insulin on board", lane([], carbs: false).title
  end

  test "it samples the whole day on a fixed grid" do
    samples = lane([]).samples

    assert_equal 0, samples.first[0]
    assert_equal Charts::DayGeometry::MINUTES, samples.last[0]
    assert_equal Charts::OnBoardLane::STEP_MIN, samples[1][0] - samples[0][0]
  end

  test "each series is scaled to its own ceiling, with a floor under both" do
    quiet = lane([ row(600, kind: "bolus", insulin: 0.2, carbs: 3.0) ])

    assert_equal Charts::OnBoardLane::MIN_INSULIN_SCALE, quiet.insulin_scale
    assert_equal Charts::OnBoardLane::MIN_CARB_SCALE, quiet.carb_scale

    busy = lane([ row(600, kind: "bolus", insulin: 7.5, carbs: 82.0) ])

    assert_equal 8, busy.insulin_scale
    assert_equal 90.0, busy.carb_scale
  end

  test "the paths start at the gutter and end at the right edge" do
    drawn = lane([ row(600, kind: "bolus", insulin: 4.0, carbs: 40.0) ])

    assert_match(/\AM #{Charts::DayGeometry.x(0)} /, drawn.insulin_path)
    assert_includes drawn.carb_path, "L #{Charts::DayGeometry.x(Charts::DayGeometry::MINUTES)} "
  end

  test "the carb tint closes along the baseline" do
    drawn = lane([ row(600, kind: "bolus", insulin: 4.0, carbs: 40.0) ])

    assert_match(/L #{Charts::DayGeometry.x(0)} #{Charts::OnBoardLane::BASELINE} Z\z/,
                 drawn.carb_fill_path)
  end

  test "a curve never leaves its plot" do
    drawn = lane([ row(600, kind: "bolus", insulin: 12.0, carbs: 140.0) ])

    ys = (drawn.insulin_path + " " + drawn.carb_path).scan(/[ML] [\d.]+ ([\d.]+)/).flatten.map(&:to_f)

    assert_operator ys.min, :>=, Charts::OnBoardLane::TOP
    assert_operator ys.max, :<=, Charts::OnBoardLane::BASELINE
  end

  test "with carbs off it still draws insulin and reports no grams" do
    drawn = lane([ row(600, kind: "bolus", insulin: 4.0, carbs: 40.0) ], carbs: false)

    assert drawn.any?
    refute drawn.carbs?
    assert_equal "peak 4.0 U", drawn.note
  end

  test "an empty day says so rather than drawing nothing" do
    assert_equal "nothing on board", lane([]).note
    refute lane([]).any?
  end

  # Reads yesterday as well as today, which is what makes the carry-over
  # possible at all (SPEC §8.3.4).
  test "it fetches the day before as well" do
    Treatment.import([
      { occurred_at: midnight - 90.minutes, day: DAY - 1, kind: "bolus",
        insulin: 6.0, source_uid: "yesterday" }
    ])

    drawn = Charts::OnBoardLane.new(DAY, timezone: "UTC")

    assert_operator drawn.samples.first[1], :>, 0, "last night's dose is still working"
  end
end
