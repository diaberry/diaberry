require "test_helper"

class Insights::EngineTest < ActiveSupport::TestCase
  def candidate(rule, rank, group: nil)
    Insights::Candidate.new(rule: rule, rank: rank, tone: :note, title: rule, body: "", group: group)
  end

  def engine_with(candidates)
    engine = Insights::Engine.new(nil)
    engine.define_singleton_method(:candidates) { candidates }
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
    # SPEC §9 lists thirteen.
    assert_equal 13, Insights::Engine::RULES.length
    assert_equal Insights::Engine::RULES.uniq.length, Insights::Engine::RULES.length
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
