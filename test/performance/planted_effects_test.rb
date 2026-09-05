require "test_helper"

# Can a verdict find a change that is really there, and does it invent ones
# that are not? (SPEC §12, LOGIC §7.)
#
# The ordinary generator has no room for a "+15 on nights" — its nights are
# already 95% in range — so each scenario first gives the person a reason to
# run an experiment (a share of nights that run high) and the change lowers
# that share. Three of them: a fix worth finding, a nudge too small for a
# fortnight, and nothing at all.
#
# No database: 180 `SyntheticDay`s per seed become `hourly` vectors, and
# `Insights::Verdict.compute` reads them the way `Experiment#decide!` does.
# Seeds are fixed, so this is deterministic — it fails when a threshold, the
# RNG, the bootstrap or the generator changes, and says by how much.
class PlantedEffectsTest < ActiveSupport::TestCase
  SEEDS = 50
  RUN_DAYS = 180
  CHANGE_DAY = 90
  LENGTHS = [ 7, 14, 30, 90 ].freeze
  NIGHT = (0...6)
  LOW = 70.0
  HIGH = 180.0

  # `DayVector` reads a `day_stats` row; here there are none, so it is handed
  # the two fields it actually asks for.
  Row = Struct.new(:hourly, :expected_count)

  setup { skip "set PERF=1 to run the planted-effect suite" unless ENV["PERF"].present? }

  test "a verdict finds the change that is there and not the one that is not" do
    tallies = Diaberry::SyntheticDay::SCENARIOS.keys.index_with { tally_for(it) }
    print_table(tallies)

    null = tallies.fetch("night_null")
    LENGTHS.each do |days|
      assert_operator null.dig(days, :working), :<=, 5,
                      "night_null called #{null.dig(days, :working)} of #{SEEDS} runs a result " \
                      "at #{days} days: the false-positive rate is over a tenth"
    end

    fix = tallies.fetch("night_fix")
    assert_operator fix.dig(90, :working), :>=, 40,
                    "a fifteen-point change has to be found at 90 days"
    assert_operator fix.dig(30, :working), :>=, 25,
                    "and most of the time at 30"

    nudge = tallies.fetch("night_nudge")
    so_far = %i[better_so_far lower_so_far coin_toss].sum { nudge.dig(7, it).to_i }
    assert_operator so_far, :>=, 30,
                    "a week over a small change is not a verdict, most of the time"
    assert_operator nudge.dig(7, :better_so_far).to_i, :>=, nudge.dig(7, :lower_so_far).to_i,
                    "and what it leans towards is the direction the change went"
  end

  private

  def tally_for(name)
    scenario = Diaberry::SyntheticDay::SCENARIOS.fetch(name)
    counts = LENGTHS.index_with { Hash.new(0) }

    SEEDS.times do |seed|
      nights = nights_for(scenario, seed)
      LENGTHS.each do |days|
        before = nights[(CHANGE_DAY - days)...CHANGE_DAY]
        since = nights[CHANGE_DAY, days]
        result = Insights::Verdict.compute(before: before, since: since, seed: seed + 1)
        counts[days][result.verdict] += 1
      end
    end
    counts
  end

  # One entry per night of the run, in the shape `Verdict` reads: the watched
  # window's time in range, and whether the sensor covered it.
  def nights_for(scenario, seed)
    plant = scenario.dup
    plant[:seed] = seed

    (0...RUN_DAYS).map do |day_number|
      day = Date.new(2026, 1, 1) + day_number
      generated = Diaberry::SyntheticDay.new(day, index: 20_000 + day_number,
                                             day_number: day_number, scenario: plant)
      vector = DayVector.new(Row.new(hourly_of(generated), 288))
      { tir: vector.tir(NIGHT), valid: vector.coverage(NIGHT) >= Insights::Thresholds::VALID_DAY_COVERAGE }
    end
  end

  def hourly_of(generated)
    midnight = Time.utc(2026, 1, 1)
    readings = generated.readings.map do |reading|
      [ midnight + reading.minute.minutes, (reading.mmol * Glucose::Units::MGDL_PER_MMOL).round ]
    end
    DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: "UTC")
  end

  VERDICTS = %i[working flat other better_so_far lower_so_far coin_toss unclear].freeze

  def print_table(tallies)
    puts
    puts "  planted effects, #{SEEDS} seeds each, #{RUN_DAYS} days, change on day #{CHANGE_DAY}"
    puts "  #{'scenario'.ljust(13)}#{'days'.rjust(5)}  #{VERDICTS.map { it.to_s.rjust(13) }.join}"
    tallies.each do |name, counts|
      LENGTHS.each do |days|
        row = VERDICTS.map { counts[days][it].to_s.rjust(13) }.join
        puts "  #{name.ljust(13)}#{days.to_s.rjust(5)}  #{row}"
      end
    end
    puts
  end
end
