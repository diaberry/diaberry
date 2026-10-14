require "test_helper"

# Not a test of arithmetic — a test that the numbers a person's card and
# verdicts are decided by are the ones SPEC §9 says they are, and that they
# live in one module rather than in thirteen rule bodies. A threshold changed
# by accident fails here with the name of what changed.
class Insights::ThresholdsTest < ActiveSupport::TestCase
  T = Insights::Thresholds

  test "the card's two thresholds, and the smallest move it draws" do
    assert_in_delta 3.0, T::TLDR_TIR, 1e-9
    assert_in_delta 2.0, T::TLDR_LOW, 1e-9
    assert_not T.const_defined?(:TLDR_CV), "ups and downs no longer decides the word"
    assert_in_delta 1.0, T::BAR_DELTA_SHOWN, 1e-9
  end

  test "what makes the card say it cannot tell" do
    assert_in_delta 70.0, T::CANT_SAY_SENSOR, 1e-9
    assert_equal 7, T::CANT_SAY_DAYS
  end

  test "a verdict needs three points and a ninety percent interval" do
    assert_in_delta 3.0, T::VERDICT_POINTS, 1e-9
    assert_in_delta 0.90, T::VERDICT_LEVEL, 1e-9
    assert_equal 2_000, T::VERDICT_RESAMPLES
  end

  test "a run's days count when the sensor covered them" do
    assert_in_delta 70.0, T::VALID_DAY_COVERAGE, 1e-9
    assert_in_delta 0.6, T::VALID_DAY_SHARE, 1e-9
  end

  test "two changes within a week cannot be told apart" do
    assert_equal 7, T::COLLISION_DAYS
  end

  test "the run lengths are the four the form offers, shortest first" do
    assert_equal [ 7, 14, 30, 90 ], T::RUN_LENGTHS
    assert_equal 3, T::RUNNING_SOFT_LIMIT
  end

  test "ignoring a pattern lasts a season, and twice a year" do
    assert_equal 90, T::MUTE_DAYS
    assert_equal 365, T::MUTE_AGAIN_DAYS
  end

  test "the source and lever constants" do
    assert_in_delta 0.25, T::HIGH_WINDOW_SHARE, 1e-9
    assert_equal 40, T::SPARK_POINTS
    assert_equal 3, T::SOURCES_SHOWN
    assert_equal 30, T::EPISODE_GAP_MIN
    assert_equal 3.hours, T::RECOVERY_WINDOW
    assert_equal 2.hours, T::REBOUND_WINDOW
    assert_in_delta 0.5, T::BOLUS_MIN_UNITS, 1e-9
    assert_equal 20, T::MEAL_MIN_GRAMS
    assert_equal(-60, T::PREBOLUS_FROM_MIN)
    assert_equal 15, T::PREBOLUS_TO_MIN
    assert_equal 30, T::PAIR_MINUTES
    assert_equal 180, T::CLEAN_DAWN_FROM
    assert_equal 480, T::CLEAN_DAWN_TO
    assert_equal 60, T::ZERO_TEMP_MINUTES
  end
end
