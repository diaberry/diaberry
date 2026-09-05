require "test_helper"

# The timeline of runs that finished and were read (SPEC §8.4.3).
class Patterns::ExperimentHistoryTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  def archived(verdict, decided_on:, **overrides)
    Experiment.create!({ text: "a walk after dinner", window: "evenings", days: 14,
                         started_on: decided_on - 14, source: "manual",
                         state: "closed", outcome: "archived",
                         verdict: verdict, decided_on: decided_on,
                         verdict_data: { "verdict" => verdict, "before_pct" => 71.0,
                                         "since_pct" => 84.0, "delta" => 13.0,
                                         "ci_low" => 11.0, "ci_high" => 15.0,
                                         "ahead_pct" => 99, "before_days" => 14,
                                         "since_days" => 14, "coverage_before" => 100,
                                         "coverage_since" => 100 } }.merge(overrides))
  end

  def rows_for(experiments) = Patterns::ExperimentHistory.new(experiments, today: TODAY).rows

  test "an entry says what it was, what it did, and when it said so" do
    entry = rows_for([ archived("working", decided_on: TODAY - 3) ]).sole

    assert_equal "a walk after dinner", entry.text
    assert_equal "It worked", entry.outcome
    assert_equal "Time in range in your evenings went from 71% to 84% over two weeks.", entry.did
    assert_equal "18 Aug", entry.day
    assert_equal "2026", entry.year
    assert_not entry.show_year, "this year needs no year under it"
  end

  test "the year hangs under the date only when it is not this one" do
    entry = rows_for([ archived("working", decided_on: Date.new(2025, 11, 2)) ]).sole

    assert entry.show_year
    assert_equal "2025", entry.year
    assert_equal "2 Nov", entry.day
  end

  test "the dot is green for a result, amber the other way, grey for everything else" do
    assert_equal "good", rows_for([ archived("working", decided_on: TODAY) ]).sole.tone
    assert_equal "warn", rows_for([ archived("other", decided_on: TODAY) ]).sole.tone
    assert_equal "quiet", rows_for([ archived("flat", decided_on: TODAY) ]).sole.tone
    assert_equal "quiet", rows_for([ archived("coin_toss", decided_on: TODAY) ]).sole.tone
    assert_equal "quiet", rows_for([ archived("unclear", decided_on: TODAY) ]).sole.tone
  end

  test "every row but the last draws its own segment of the spine" do
    rows = rows_for([ archived("working", decided_on: TODAY),
                      archived("flat", decided_on: TODAY - 20),
                      archived("other", decided_on: TODAY - 40) ])

    assert_equal [ true, true, false ], rows.map(&:spine)
  end

  test "a run's reason survives into the history" do
    entry = rows_for([ archived("working", decided_on: TODAY, note: "my nurse suggested it") ]).sole

    assert_equal "my nurse suggested it", entry.note
    assert_nil rows_for([ archived("working", decided_on: TODAY) ]).sole.note
  end

  test "the scope is archived runs with an answer, newest first" do
    kept = archived("working", decided_on: TODAY - 1)
    older = archived("flat", decided_on: TODAY - 30, text: "an older one")
    Experiment.create!(text: "stopped early", window: "all", days: 14, started_on: TODAY - 20,
                       source: "manual", state: "closed", outcome: "stopped")
    archived("working", decided_on: TODAY - 5, text: "removed").update!(deleted_at: Time.current)
    Experiment.create!(text: "still going", window: "all", days: 14, started_on: TODAY,
                       source: "manual")

    texts = Experiment.history.order(decided_on: :desc, id: :desc).pluck(:text)

    assert_equal [ kept.text, older.text ], texts
  end

  test "nothing archived is nothing to open" do
    assert_not Patterns::ExperimentHistory.new([], today: TODAY).any?
    assert_empty Patterns::ExperimentHistory.new([], today: TODAY).rows
  end
end
