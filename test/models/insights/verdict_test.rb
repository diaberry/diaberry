require "test_helper"

# The seven verdicts, from LOGIC's fixtures (SPEC §8.4.3). Pure: no database,
# no experiment, just the arrays and the seed. These pin the whole chain — the
# thresholds, the bootstrap, the draw order and the generator — so a change to
# any of them fails here with the number it now produces.
class Insights::VerdictTest < ActiveSupport::TestCase
  BEFORE_MID  = [ 61, 66, 70, 72, 68, 75, 71, 69, 66, 74, 70, 73, 67, 71 ].freeze
  SINCE_HIGH  = [ 84, 79, 88, 90, 82, 86, 91, 85, 80, 89, 87, 83, 86, 88 ].freeze
  SINCE_SAME  = [ 63, 68, 69, 74, 66, 76, 70, 71, 65, 72, 71, 72, 68, 70 ].freeze
  # Two noisy sides: the same wide spread, six points apart.
  NOISY_LOW   = [ 40, 95, 60, 88, 52, 97, 45, 90, 70, 98, 38, 92, 66, 85 ].freeze
  NOISY_HIGH  = [ 55, 96, 72, 90, 60, 99, 58, 94, 78, 97, 50, 95, 71, 89 ].freeze
  NOISY_NUDGE = [ 46, 96, 65, 90, 56, 99, 49, 93, 74, 97, 42, 94, 69, 88 ].freeze

  # Every day valid, unless a count of invalid ones is given: those replace the
  # last entries, which is what a sensor that came off mid-run looks like.
  def days(values, invalid: 0)
    values.each_with_index.map do |value, index|
      valid = index < values.length - invalid
      { tir: valid ? value.to_f : nil, valid: valid }
    end
  end

  def compute(before, since, seed:, collision: nil, invalid_before: 0, invalid_since: 0)
    Insights::Verdict.compute(before: days(before, invalid: invalid_before),
                              since: days(since, invalid: invalid_since),
                              seed: seed, collision: collision)
  end

  # ---- the four that are a result ---------------------------------------

  test "a rise the interval clears is IT WORKED" do
    result = compute(BEFORE_MID, SINCE_HIGH, seed: 1)

    assert_equal :working, result.verdict
    assert_nil result.reason
    assert_in_delta 69.5, result.before_pct, 1e-4
    assert_in_delta 85.5714, result.since_pct, 1e-4
    assert_in_delta 16.0714, result.delta, 1e-4
    assert_in_delta 13.8571, result.ci_low, 1e-4
    assert_in_delta 18.2857, result.ci_high, 1e-4
    assert_equal 100, result.ahead_pct.round
    assert_nil result.settles_days, "there is nothing left to settle"
  end

  test "two sides within three points is NO DIFFERENCE, whatever the interval says" do
    result = compute(BEFORE_MID, SINCE_SAME, seed: 2)

    assert_equal :flat, result.verdict
    assert_in_delta 0.1429, result.delta, 1e-4
    assert_in_delta(-2.0, result.ci_low, 1e-4)
    assert_in_delta 2.2893, result.ci_high, 1e-4
    assert_equal 51, result.ahead_pct.round
    assert_nil result.settles_days
  end

  test "a fall the interval clears is WENT THE OTHER WAY" do
    result = compute(SINCE_HIGH, BEFORE_MID, seed: 3)

    assert_equal :other, result.verdict
    assert_in_delta(-16.0714, result.delta, 1e-4)
    assert_in_delta(-18.1429, result.ci_low, 1e-4)
    assert_in_delta(-13.8571, result.ci_high, 1e-4)
    assert_equal 0, result.ahead_pct.round
  end

  # ---- the one that says what it can, and what would settle it ----------

  # A run that moved and could not prove it is a coin toss, whichever way it
  # leaned. It used to be given a direction — LOOKS BETTER SO FAR — and a
  # direction nobody can stand behind says nothing (a maintainer decision, §8.4.3).
  # The lean survives as the replay count, which is evidence rather than a
  # verdict.
  test "six points on noisy days is A COIN TOSS, and says which way it leaned" do
    result = compute(NOISY_LOW, NOISY_HIGH, seed: 4)

    assert_equal :coin_toss, result.verdict
    assert_in_delta 6.2857, result.delta, 1e-4
    assert_in_delta(-6.0071, result.ci_low, 1e-4)
    assert_in_delta 18.4357, result.ci_high, 1e-4
    assert_equal 80, result.ahead_pct.round, "four replays in five came out ahead"
    assert_equal 90, result.settles_days, "a fortnight cannot prove it; three months would"
  end

  test "the same six points the other way is the same verdict" do
    result = compute(NOISY_HIGH, NOISY_LOW, seed: 6)

    assert_equal :coin_toss, result.verdict
    assert_in_delta(-6.2857, result.delta, 1e-4)
    assert_equal 19, result.ahead_pct.round, "so eighty-one came out behind"
    assert_equal 90, result.settles_days
  end

  test "three points on noisy days is A COIN TOSS too, and nothing would settle it" do
    result = compute(NOISY_LOW, NOISY_NUDGE, seed: 7)

    assert_equal :coin_toss, result.verdict
    assert_in_delta 3.0, result.delta, 1e-4
    assert_equal 64, result.ahead_pct.round, "just past two replays in three"
    assert_nil result.settles_days, "even three months might not"
  end

  # There is no cut between leaning and not any more: 80 replays in 100 and 64
  # in 100 are the same verdict, and the number is what tells them apart.
  test "a strong lean and a true toss are one verdict with two replay counts" do
    leaning = compute(NOISY_LOW, NOISY_HIGH, seed: 4)
    coin = compute(NOISY_LOW, NOISY_NUDGE, seed: 7)

    assert_equal :coin_toss, leaning.verdict
    assert_equal :coin_toss, coin.verdict
    assert_operator leaning.ahead_pct, :>, coin.ahead_pct
  end

  test "a coin toss never claims more than its replay count" do
    [ compute(NOISY_LOW, NOISY_HIGH, seed: 4),
      compute(NOISY_HIGH, NOISY_LOW, seed: 6),
      compute(NOISY_LOW, NOISY_NUDGE, seed: 7) ].each do |result|
      assert result.so_far?
      assert_operator result.ci_low, :<=, 0.0
      assert_operator result.ci_high, :>=, 0.0, "the interval must straddle zero, or it is a result"
    end
  end

  # ---- the two honest blockers ------------------------------------------

  test "eight valid days of fourteen is too few to compare" do
    result = compute(BEFORE_MID, SINCE_HIGH, seed: 1, invalid_since: 6)

    assert_equal :unclear, result.verdict
    assert_equal :sensor, result.reason
    assert_equal 8, result.since_days
    assert_equal 57, result.coverage_since
    assert_nil result.ci_low, "there is no interval to report"
    assert_in_delta 16.125, result.delta, 1e-4,
                    "the two averages are still true, over the days that counted"
  end

  test "nine valid days of fourteen passes the gate" do
    result = compute(BEFORE_MID, SINCE_HIGH, seed: 1, invalid_since: 5)

    assert_equal :working, result.verdict
    assert_equal 9, result.since_days
    assert_equal 64, result.coverage_since
  end

  test "the sensor gate looks at both sides" do
    result = compute(BEFORE_MID, SINCE_HIGH, seed: 1, invalid_before: 6)

    assert_equal :unclear, result.verdict
    assert_equal :sensor, result.reason
    assert_equal 57, result.coverage_before
    assert_equal 100, result.coverage_since
  end

  test "a run with nothing on one side reports no average rather than zero" do
    result = compute(BEFORE_MID, SINCE_HIGH, seed: 1, invalid_since: 14)

    assert_equal :unclear, result.verdict
    assert_equal :sensor, result.reason
    assert_nil result.since_pct
    assert_nil result.delta, "there is no difference between a number and nothing"
  end

  test "two changes within a week cannot be judged apart" do
    result = compute(BEFORE_MID, SINCE_HIGH, seed: 1, collision: 42)

    assert_equal :unclear, result.verdict
    assert_equal :collision, result.reason
    assert_equal 42, result.collided_with
    assert_in_delta 16.0714, result.delta, 1e-4
    assert_nil result.ci_low
  end

  test "the sensor beats a collision: it is the more basic complaint" do
    result = compute(BEFORE_MID, SINCE_HIGH, seed: 1, collision: 42, invalid_since: 6)

    assert_equal :sensor, result.reason
    assert_nil result.collided_with
  end

  test "a collision beats a coin toss" do
    leaning = compute(NOISY_LOW, NOISY_HIGH, seed: 4)
    assert_equal :coin_toss, leaning.verdict

    collided = compute(NOISY_LOW, NOISY_HIGH, seed: 4, collision: 9)
    assert_equal :unclear, collided.verdict
  end

  # ---- what gets written to the row -------------------------------------

  test "the stored shape rounds to two decimals and keeps every key" do
    stored = compute(NOISY_LOW, NOISY_HIGH, seed: 4).to_h

    assert_equal "coin_toss", stored[:verdict]
    assert_nil stored[:reason]
    assert_in_delta 6.29, stored[:delta], 1e-9
    assert_in_delta 72.57, stored[:before_pct], 1e-9
    assert_in_delta(-6.01, stored[:ci_low], 1e-9)
    assert_equal 80, stored[:ahead_pct]
    assert_equal 90, stored[:settles_days]
    assert_equal 14, stored[:before_days]
    assert_equal 100, stored[:coverage_before]
    assert_nil stored[:collided_with]
  end

  test "a blocked verdict stores its reason and no interval" do
    stored = compute(BEFORE_MID, SINCE_HIGH, seed: 1, collision: 7).to_h

    assert_equal "unclear", stored[:verdict]
    assert_equal "collision", stored[:reason]
    assert_equal 7, stored[:collided_with]
    assert_nil stored[:ci_low]
    assert_nil stored[:ahead_pct]
  end

  # ---- determinism ------------------------------------------------------

  test "the same run always gets the same answer" do
    assert_equal compute(NOISY_LOW, NOISY_HIGH, seed: 4).to_h,
                 compute(NOISY_LOW, NOISY_HIGH, seed: 4).to_h
  end

  # What "test for longer" is for: the same six points, on the same shape of
  # days, is a coin toss at two weeks and a result at ten. Nothing about the
  # change got better — there was simply enough of it to tell.
  test "a longer run over the same shape settles what a shorter one could not" do
    short = compute(NOISY_LOW, NOISY_HIGH, seed: 4)
    long = compute(NOISY_LOW * 5, NOISY_HIGH * 5, seed: 4)

    assert_equal :coin_toss, short.verdict
    assert_equal :working, long.verdict
    assert_in_delta short.delta, long.delta, 1e-9, "and the difference itself has not moved"
    assert_operator long.ci_high - long.ci_low, :<, short.ci_high - short.ci_low
  end
end
