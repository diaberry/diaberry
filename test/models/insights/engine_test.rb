require "test_helper"

class Insights::EngineTest < ActiveSupport::TestCase
  def candidate(rule, rank, group: nil, subject: "")
    Insights::Candidate.new(rule: rule, rank: rank, tone: :note, title: rule, body_source: "",
                            group: group, subject: subject)
  end

  def engine_with(candidates)
    engine = Insights::Engine.new(nil)
    engine.define_singleton_method(:candidates) { candidates }
    engine
  end

  # Muting happens between the rules and the deduplication, so these build a
  # real engine and stub only what the rules returned.
  def engine_over(candidates, mutes: {})
    engine = Insights::Engine.new(nil, mutes: mutes)
    engine.define_singleton_method(:from_rules) { candidates }
    engine
  end

  test "the best three win, highest rank first" do
    engine = engine_with([
      candidate("a", 10), candidate("b", 90), candidate("c", 50), candidate("d", 70)
    ])

    assert_equal %w[b d c], engine.top.map(&:title)
  end

  test "two insights about lows become the better one" do
    engine = engine_with([
      candidate("lows on 4 days", 64, group: :lows),
      candidate("overnight lows", 45, group: :lows),
      candidate("runs high", 30)
    ])

    titles = engine.deduplicated.map(&:title)

    assert_equal 2, titles.length
    assert_includes titles, "lows on 4 days"
    assert_not_includes titles, "overnight lows"
    assert_includes titles, "runs high"
  end

  test "insights without a group are never deduplicated against each other" do
    engine = engine_with([ candidate("a", 10), candidate("b", 10) ])

    assert_equal 2, engine.deduplicated.length
  end

  test "fewer than three insights is fine" do
    assert_equal 1, engine_with([ candidate("only", 5) ]).top.length
    assert_empty engine_with([]).top
  end

  test "every rule in the catalogue is registered" do
    # A count here would have to be edited by every task that adds a rule, and
    # a number nobody can check is a number nobody updates. The registry is
    # asserted against the files instead: a rule that exists and is not in
    # `RULES` never runs, which is the failure worth catching.
    written = Dir[Rails.root.join("app/models/insights/rules/*.rb")]
               .map { File.basename(it, ".rb") } - [ "base" ]

    assert_equal written.sort, Insights::Engine::RULES.map(&:key).sort
    assert_equal Insights::Engine::RULES.uniq.length, Insights::Engine::RULES.length
  end

  # ---- Ignore (SPEC §8.4.2) ---------------------------------------------

  test "a muted pattern is not offered" do
    engine = engine_over([ candidate("low_days", 64), candidate("runs_high", 30) ],
                         mutes: { [ "low_days", "" ] => Current.today + 90 })

    assert_equal [ "runs_high" ], engine.top.map(&:title)
  end

  test "muting one subject leaves the same rule about another alone" do
    engine = engine_over([ candidate("time_of_day_highs", 40, subject: "afternoon"),
                           candidate("time_of_day_highs", 30, subject: "evening") ],
                         mutes: { [ "time_of_day_highs", "afternoon" ] => Current.today + 90 })

    assert_equal 1, engine.top.length
    assert_equal "evening", engine.top.first.subject
  end

  test "muting is done before deduplication, so a group's second-best gets its turn" do
    engine = engine_over([ candidate("low_days", 64, group: :lows),
                           candidate("overnight_lows", 45, group: :lows) ],
                         mutes: { [ "low_days", "" ] => Current.today + 90 })

    assert_equal [ "overnight_lows" ], engine.top.map(&:title),
                 "the muted row must not take its group down with it"
  end

  test "no mutes at all is the report's case, and costs nothing" do
    engine = Insights::Engine.new(nil, mutes: nil)

    assert_equal({}, engine.instance_variable_get(:@mutes))
  end

  test "a data-quality warning outranks most of what it would undermine" do
    engine = engine_with([
      candidate("sensor off", Insights::Rules::SensorGaps::THRESHOLD.to_i),
      candidate("weekends differ", 28),
      candidate("best stretch", 14)
    ])

    assert_equal "sensor off", engine.top.first.title
  end
end
