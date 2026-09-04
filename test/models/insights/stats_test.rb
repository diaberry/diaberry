require "test_helper"

# The bootstrap is what stops a verdict from calling an ordinary swing a
# result (SPEC §8.4.3). It has to give the same answer every time it is asked
# about the same run, so these fixtures pin the algorithm, the draw order and
# the random number generator together: change any one of them and they fail
# with the number they now produce.
class Insights::StatsTest < ActiveSupport::TestCase
  BEFORE_MID  = [ 61, 66, 70, 72, 68, 75, 71, 69, 66, 74, 70, 73, 67, 71 ].map(&:to_f)
  SINCE_HIGH  = [ 84, 79, 88, 90, 82, 86, 91, 85, 80, 89, 87, 83, 86, 88 ].map(&:to_f)
  SINCE_SAME  = [ 63, 68, 69, 74, 66, 76, 70, 71, 65, 72, 71, 72, 68, 70 ].map(&:to_f)
  # Two noisy sides: the same eighteen-point spread, six points apart.
  NOISY_LOW   = [ 40, 95, 60, 88, 52, 97, 45, 90, 70, 98, 38, 92, 66, 85 ].map(&:to_f)
  NOISY_HIGH  = [ 55, 96, 72, 90, 60, 99, 58, 94, 78, 97, 50, 95, 71, 89 ].map(&:to_f)
  NOISY_NUDGE = [ 46, 96, 65, 90, 56, 99, 49, 93, 74, 97, 42, 94, 69, 88 ].map(&:to_f)

  test "the mean is the mean and the median interpolates" do
    assert_in_delta 69.5, Insights::Stats.mean(BEFORE_MID), 1e-9
    assert_in_delta 70.0, Insights::Stats.median(BEFORE_MID), 1e-9
    assert_in_delta 2.0, Insights::Stats.median([ 3.0, 1.0, 2.0 ]), 1e-9
    assert_in_delta 1.5, Insights::Stats.median([ 2.0, 1.0 ]), 1e-9
  end

  test "the generator behind it is the one the fixtures were computed with" do
    rng = Diaberry::SeededRandom.new(1)
    floats = Array.new(5) { rng.next_float.round(6) }

    assert_equal [ 0.627074, 0.002736, 0.527447, 0.981051, 0.968378 ], floats

    rng = Diaberry::SeededRandom.new(1)
    assert_equal [ 8, 0, 7, 13, 13 ], Array.new(5) { (rng.next_float * 14).floor }
  end

  test "a real rise clears zero by a wide margin" do
    low, high, ahead = Insights::Stats.bootstrap_delta(BEFORE_MID, SINCE_HIGH, seed: 1)

    assert_in_delta 13.8571, low, 1e-4
    assert_in_delta 18.2857, high, 1e-4
    assert_equal 100, ahead.round
  end

  test "two sides that barely moved straddle zero" do
    low, high, ahead = Insights::Stats.bootstrap_delta(BEFORE_MID, SINCE_SAME, seed: 2)

    assert_in_delta(-2.0, low, 1e-4)
    assert_in_delta 2.2893, high, 1e-4
    assert_equal 51, ahead.round
  end

  test "a real fall clears zero on the other side" do
    low, high, ahead = Insights::Stats.bootstrap_delta(SINCE_HIGH, BEFORE_MID, seed: 3)

    assert_in_delta(-18.1429, low, 1e-4)
    assert_in_delta(-13.8571, high, 1e-4)
    assert_equal 0, ahead.round
  end

  test "a six-point rise on noisy days does not clear zero, but leans" do
    low, high, ahead = Insights::Stats.bootstrap_delta(NOISY_LOW, NOISY_HIGH, seed: 4)

    assert_in_delta(-6.0071, low, 1e-4)
    assert_in_delta 18.4357, high, 1e-4
    assert_equal 80, ahead.round, "four replays in five came out ahead"
  end

  test "the same six points the other way lean the other way" do
    low, high, ahead = Insights::Stats.bootstrap_delta(NOISY_HIGH, NOISY_LOW, seed: 6)

    assert_in_delta(-18.2893, low, 1e-4)
    assert_in_delta 5.6429, high, 1e-4
    assert_equal 19, ahead.round
  end

  test "three points on noisy days is a coin toss" do
    low, high, ahead = Insights::Stats.bootstrap_delta(NOISY_LOW, NOISY_NUDGE, seed: 7)

    assert_in_delta(-10.075, low, 1e-4)
    assert_in_delta 16.2143, high, 1e-4
    assert_equal 64, ahead.round, "just past two replays in three"
  end

  test "the interval always contains the difference it is about" do
    low, high, = Insights::Stats.bootstrap_delta(NOISY_LOW, NOISY_HIGH, seed: 4)
    delta = Insights::Stats.mean(NOISY_HIGH) - Insights::Stats.mean(NOISY_LOW)

    assert_operator low, :<=, delta
    assert_operator high, :>=, delta
  end

  test "the same seed gives the same answer twice" do
    first  = Insights::Stats.bootstrap_delta(NOISY_LOW, NOISY_HIGH, seed: 4)
    second = Insights::Stats.bootstrap_delta(NOISY_LOW, NOISY_HIGH, seed: 4)

    assert_equal first, second
  end

  test "a different seed gives a different answer to the same question" do
    one = Insights::Stats.bootstrap_delta(BEFORE_MID, SINCE_HIGH, seed: 1)
    two = Insights::Stats.bootstrap_delta(BEFORE_MID, SINCE_HIGH, seed: 2)

    assert_not_equal one.first(2), two.first(2)
    # …but not a different verdict: a real effect survives the seed.
    assert_operator two[0], :>, 0.0
  end

  test "the draw order is every before-side draw, then every since-side draw" do
    # Sides of different lengths, so spending the same random stream in the
    # other order lands somewhere else. That is what makes the order part of
    # the contract rather than an implementation detail nobody would notice.
    before = [ 0.0, 0.0, 100.0 ]
    since  = [ 0.0, 100.0 ]

    replay = ->(first, second) {
      rng = Diaberry::SeededRandom.new(9)
      Array.new(8) {
        [ Array.new(first.length) { first[(rng.next_float * first.length).floor] },
          Array.new(second.length) { second[(rng.next_float * second.length).floor] } ]
      }
    }
    ours    = replay.call(before, since).map { |b, s| Insights::Stats.mean(s) - Insights::Stats.mean(b) }
    swapped = replay.call(since, before).map { |s, b| Insights::Stats.mean(s) - Insights::Stats.mean(b) }

    assert_not_equal ours, swapped, "the two orders must differ, or this test proves nothing"

    low, high, = Insights::Stats.bootstrap_delta(before, since, seed: 9, resamples: 8)

    assert_in_delta Glucose::Stats.quantile(ours.sort, 0.05), low, 1e-9
    assert_in_delta Glucose::Stats.quantile(ours.sort, 0.95), high, 1e-9
  end

  test "a wider interval comes from fewer days, which is the whole point" do
    short = Insights::Stats.bootstrap_delta(NOISY_LOW.first(4), NOISY_HIGH.first(4), seed: 4)
    long  = Insights::Stats.bootstrap_delta(NOISY_LOW, NOISY_HIGH, seed: 4)

    assert_operator short[1] - short[0], :>, long[1] - long[0]
  end
end
