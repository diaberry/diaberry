require "test_helper"

# The fixture generator behind every seed and half the system tests
# (SPEC §10.5). Two things are asserted here and nowhere else.
#
# **A date generates one day, for ever.** Three of them are pinned by
# checksum. `SyntheticDay` draws from one RNG stream in a fixed order, so a
# draw added, removed or moved changes every reading after it — which is fine
# when it is deliberate and a disaster when it is not. If this fails and the
# change was meant, update the digests in the same commit and say what moved.
#
# **A scenario plants what it says it plants** (LOGIC §7.2), without touching
# the day's own stream: the same date with no scenario is unchanged.
class SyntheticDayTest < ActiveSupport::TestCase
  # Three dates, one per interesting corner: an ordinary day, one carrying a
  # sensor start, one carrying a site change.
  PINNED = {
    Date.new(2026, 3, 14) => "953fd8097ddd0ff4",
    Date.new(2026, 6, 1) => "c9dcfcb904ee3ad7",
    Date.new(2026, 9, 5) => "1d7b064d0afb4ee1"
  }.freeze

  def digest_of(day)
    generated = Diaberry::SyntheticDay.new(day)
    body = generated.readings.map { "#{it.minute}:#{it.mmol.round(6)}" }.join(",")
    Digest::SHA256.hexdigest(body).first(16)
  end

  test "a date generates the same day it has always generated" do
    PINNED.each do |day, digest|
      assert_equal digest, digest_of(day),
                   "#{day} generates different readings than it did. If that was the point, " \
                   "put the new digest here and say in the commit what moved the RNG."
    end
  end

  test "a day is the same whether or not it is asked twice" do
    day = Date.new(2026, 3, 14)
    assert_equal digest_of(day), digest_of(day)
  end

  # ---- scenarios (LOGIC §7.2) -------------------------------------------

  def scenario(name) = Diaberry::SyntheticDay::SCENARIOS.fetch(name)

  test "a scenario plants roughly the share of bad nights it names" do
    plant = scenario("night_fix")
    before = (0...90).count { plant.day_for(it).last }
    after = (90...180).count { plant.day_for(it).last }

    assert_in_delta 0.35, before / 90.0, 0.1
    assert_in_delta 0.05, after / 90.0, 0.05
  end

  test "the archetype and the bad night are drawn from one stream, in order" do
    plant = scenario("night_null")
    rows = (0...300).map { plant.day_for(it) }

    # Two draws from the same stream would make a bad night and one particular
    # archetype the same coin, and the plant would be measuring the archetype.
    bad = rows.select(&:last).map(&:first).tally
    assert_operator bad.keys.length, :>=, 4, "bad nights fall on every kind"
    assert_equal Diaberry::SyntheticDay::KINDS.uniq.sort, rows.map(&:first).uniq.sort
  end

  test "a scenario does not move the day's own stream" do
    day = Date.new(2026, 6, 1)
    plain = Diaberry::SyntheticDay.new(day)
    planted = Diaberry::SyntheticDay.new(day, day_number: 0, scenario: scenario("night_null"),
                                         kind: plain.kind)

    assert_equal plain.doses.map { [ it.minute, it.units, it.kind ] },
                 planted.doses.map { [ it.minute, it.units, it.kind ] },
                 "the doses come from `@rng`, which a scenario must not touch"
    assert_equal plain.meals, planted.meals
  end

  test "a bad night is raised where the scenario says and nowhere else" do
    day = Date.new(2026, 6, 1)
    plant = Diaberry::SyntheticDay::Scenario.new(share_before: 1.0, share_after: 1.0,
                                                 change_day: 0, seed: 0)
    calm = Diaberry::SyntheticDay::Scenario.new(share_before: 0.0, share_after: 0.0,
                                                change_day: 0, seed: 0)
    bad = Diaberry::SyntheticDay.new(day, day_number: 0, scenario: plant, kind: "steady")
    good = Diaberry::SyntheticDay.new(day, day_number: 0, scenario: calm, kind: "steady")

    inside = ->(readings) { readings.select { (60...300).cover?(it.minute) }.map(&:mmol) }
    outside = ->(readings) { readings.select { it.minute > 420 }.map(&:mmol) }

    assert_operator Insights::Stats.mean(inside.call(bad.readings)) -
                      Insights::Stats.mean(inside.call(good.readings)), :>, 3.0
    assert_in_delta Insights::Stats.mean(outside.call(bad.readings)),
                    Insights::Stats.mean(outside.call(good.readings)), 0.5
  end
end
