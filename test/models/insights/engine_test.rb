require "test_helper"

class Insights::EngineTest < ActiveSupport::TestCase
  def candidate(rule, rank, lane: :useful, group: nil, subject: "", explains: false, window: "all")
    Insights::Candidate.new(rule: rule, rank: rank, tone: :note, title: rule, body_source: "",
                            lane: lane, group: group, subject: subject, explains: explains, window: window)
  end

  # Ignores happen between the rules and the spots, so these build a real
  # engine and stub only what the rules returned.
  def engine_over(*candidates, **ignores)
    engine = Insights::Engine.new(nil, **ignores)
    engine.define_singleton_method(:from_rules) { candidates }
    engine
  end

  LOWS = [ "low_days", 64, { lane: :lows, group: :lows, subject: "night" } ].freeze
  HIGHS = [ "time_of_day_highs", 30, { lane: :highs, subject: "morning" } ].freeze

  def lows = candidate(LOWS[0], LOWS[1], **LOWS[2])
  def highs = candidate(HIGHS[0], HIGHS[1], **HIGHS[2])

  # ---- the three spots (SPEC §9) ----------------------------------------

  test "lows, highs, then useful, whatever their ranks, and the rest by rank" do
    engine = engine_over(candidate("meals", 90), candidate("sites", 50), highs,
                         candidate("dawn_climb", 20, lane: :highs), lows,
                         candidate("big_boluses", 55, lane: :lows))

    assert_equal %w[low_days time_of_day_highs meals], engine.shown.map(&:rule)
    assert_equal %w[big_boluses sites dawn_climb], engine.rest.map(&:rule)
  end

  test "a spot with no lows or no highs goes to the next useful row, never to a second of the other" do
    second = candidate("big_boluses", 99, lane: :lows)
    engine = engine_over(lows, second, candidate("a", 10), candidate("b", 9), candidate("c", 8))

    assert_equal %w[big_boluses a b], engine.shown.map(&:rule)
    assert_equal %w[low_days c], engine.rest.map(&:rule)
  end

  test "a row that explains the lows goes ahead of one that counts them" do
    cause = candidate("afterglow", 41, lane: :lows, group: :presets, explains: true)
    louder = candidate("preset", 50, lane: :lows, group: :presets)
    engine = engine_over(lows, louder, cause, highs)

    assert_equal %w[afterglow time_of_day_highs], engine.shown.map(&:rule)
    assert_equal %w[low_days], engine.rest.map(&:rule)
  end

  test "fewer than three is fine" do
    assert_equal %w[low_days], engine_over(lows, candidate("big_boluses", 5, lane: :lows)).shown.map(&:rule)
    assert_empty engine_over.shown
    assert_empty engine_over.rest
  end

  test "two insights in one group become the better one, and the other is not in the rest" do
    engine = engine_over(lows, candidate("other", 45, lane: :lows, group: :lows), candidate("a", 1))

    assert_equal %w[low_days a], engine.shown.map(&:rule)
    assert_empty engine.rest
  end

  test "insights without a group are never deduplicated against each other" do
    assert_equal 2, engine_over(candidate("a", 10), candidate("b", 10)).deduplicated.length
  end

  test "a climb that began before breakfast takes the place of mornings that ran high, and of nothing else" do
    climb = candidate("dawn_climb", 40, lane: :highs, explains: true, window: "mornings")
    top = ->(**options) { engine_over(climb, candidate("time_of_day_highs", 60, lane: :highs, **options)).shown.sole.rule }

    assert_equal "dawn_climb", top.(window: "mornings")
    assert_equal "time_of_day_highs", top.(window: "afternoons")
    assert_equal "time_of_day_highs", top.(window: "mornings", explains: true)
  end

  test "a climb that began at breakfast is not said beside mornings that ran high, even with the higher rank" do
    climb = candidate("dawn_climb", 60, lane: :highs, window: "mornings")
    engine = engine_over(climb, candidate("time_of_day_highs", 30, lane: :highs, window: "mornings"), lows,
                         candidate("a", 2), candidate("b", 1))

    assert_equal %w[low_days time_of_day_highs a], engine.shown.map(&:rule)
    assert_equal %w[b], engine.rest.map(&:rule)
    assert_equal "dawn_climb", engine_over(climb).shown.sole.rule
  end

  test "mornings are said once, also behind another highs row" do
    climb = candidate("dawn_climb", 60, lane: :highs, window: "mornings")
    rebound = candidate("rebound_highs", 90, lane: :highs)

    assert_equal %w[time_of_day_highs], engine_over(rebound, climb, mornings).rest.map(&:rule)
    afternoons = candidate("time_of_day_highs", 70, lane: :highs, window: "afternoons")
    assert_equal %w[time_of_day_highs dawn_climb], engine_over(rebound, climb, afternoons).rest.map(&:rule)
  end

  test "ignoring the mornings today does not bring the climb up in their place" do
    climb = candidate("dawn_climb", 60, lane: :highs, window: "mornings")
    engine = engine_over(mornings, climb, today: [ [ "time_of_day_highs", "" ] ])

    assert_empty engine.shown
    assert_empty engine.rest
  end

  # ---- a meal under its own part of the day (SPEC §9) -------------------

  def mornings(**options) = candidate("time_of_day_highs", 60, lane: :highs, window: "mornings", **options)

  def breakfast
    candidate("breakfast", 50).tap { it.joins = "mornings" }
  end

  test "a meal goes under the highs row about its part of the day, and the next useful row moves up" do
    highs = mornings.tap { |row| row.body_source = "the denominator"; row.ask = "Mornings?" }
    engine = engine_over(lows, highs, breakfast.tap { it.ask = "Breakfast?" }, candidate("a", 20), candidate("b", 10))

    assert_equal %w[low_days time_of_day_highs a], engine.shown.map(&:rule)
    assert_equal %w[b], engine.rest.map(&:rule)
    assert_equal "breakfast", engine.shown.second.body
    assert_equal "Mornings? Breakfast?", engine.shown.second.ask
  end

  test "the meal's own grey line goes under the rows of the one it joins" do
    with = ->(row, line) { row.tap { |r| r.evidence_source = -> { Insights::Evidence.new(lead: "x", rows: [ 1 ], counterweight: line) } } }

    row = engine_over(with.(mornings, "Two stayed."), with.(breakfast, "5.4 and 3.0.")).shown.sole
    assert_equal "Two stayed. 5.4 and 3.0.", row.evidence.counterweight
    assert_equal [ 1 ], row.evidence.rows
    assert_equal "5.4 and 3.0.",
                 engine_over(with.(mornings, nil), with.(breakfast, "5.4 and 3.0.")).shown.sole.evidence.counterweight
  end

  test "what the highs row could say about why stays in front of the meal" do
    highs = mornings.tap { it.cause_source = -> { "Bolused late." } }

    assert_equal "Bolused late. breakfast", engine_over(highs, breakfast).shown.sole.body
  end

  test "a meal keeps its own row when the highs spot is about something else" do
    climb = candidate("dawn_climb", 40, lane: :highs, explains: true, window: "mornings")

    assert_equal %w[dawn_climb breakfast], engine_over(climb, mornings, breakfast).shown.map(&:rule)
    assert_equal %w[time_of_day_highs breakfast],
                 engine_over(candidate("time_of_day_highs", 60, lane: :highs, window: "evenings"), breakfast).shown.map(&:rule)
    assert_equal %w[breakfast], engine_over(breakfast).shown.map(&:rule)
  end

  test "an ignored meal does not come back under the highs row" do
    [ { today: [ [ "breakfast", "" ] ] }, { settled: [ [ "breakfast", "" ] ] } ].each do |ignores|
      row = engine_over(mornings, breakfast, **ignores).shown.sole

      assert_equal "time_of_day_highs", row.rule
      assert_equal "", row.body
    end
  end

  test "ignoring the joined row today does not bring the meal up in its place" do
    engine = engine_over(mornings, breakfast, today: [ [ "time_of_day_highs", "" ] ])

    assert_empty engine.shown
    assert_empty engine.rest
  end

  test "the best stretch is last however long it is, shown or in the rest" do
    stretch = candidate("best_stretch", 100)

    assert_equal %w[sites best_stretch], engine_over(stretch, candidate("sites", 5)).shown.map(&:rule)
    engine = engine_over(stretch, lows, highs, candidate("sites", 5), candidate("meals", 4))
    assert_equal %w[low_days time_of_day_highs sites], engine.shown.map(&:rule)
    assert_equal %w[meals best_stretch], engine.rest.map(&:rule)
  end

  test "every rule has a spot it competes for" do
    lanes = Insights::Engine::RULES.group_by(&:lane).transform_values { it.map(&:key).sort }

    assert_equal %w[bedtime_and_night_lows exercise_afterglow low_days lows_after_big_boluses presets_that_end_low], lanes[:lows]
    assert_equal %w[dawn_climb late_bolus_high_nights rebound_highs time_of_day_highs], lanes[:highs]
    assert_empty lanes.keys - Insights::Rules::Base::LANES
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

  # ---- Ignore (SPEC §3.22, §8.4.2) --------------------------------------

  test "ignored today, the spot stays empty and nothing else moves" do
    all = [ lows, highs, candidate("big_boluses", 50, lane: :lows), candidate("a", 20), candidate("b", 10) ]
    engine = engine_over(*all, today: [ %w[low_days night] ])

    assert_equal %w[time_of_day_highs a], engine.shown.map(&:rule)
    assert_equal %w[big_boluses b], engine.rest.map(&:rule)
  end

  test "ignored before today, the next one has its turn" do
    all = [ lows, highs, candidate("big_boluses", 50, lane: :lows), candidate("a", 20) ]
    engine = engine_over(*all, settled: [ %w[low_days night] ])

    assert_equal %w[big_boluses time_of_day_highs a], engine.shown.map(&:rule)
  end

  test "ignoring a row in the rest leaves the spots alone" do
    engine = engine_over(lows, highs, candidate("a", 20), candidate("b", 10), today: [ [ "b", "" ] ])

    assert_equal %w[low_days time_of_day_highs a], engine.shown.map(&:rule)
    assert_empty engine.rest
  end

  test "an ignore is about one subject" do
    engine = engine_over(lows, settled: [ %w[low_days afternoon] ], today: [ %w[low_days spread] ])

    assert_equal %w[low_days], engine.shown.map(&:rule)
  end

  test "an ignore written before the rule had subjects covers all of them" do
    assert_empty engine_over(lows, settled: [ [ "low_days", "" ] ]).shown
    assert_empty engine_over(lows, today: [ [ "low_days", "" ] ]).shown
  end

  test "settled ignores are dropped before deduplication, so a group's second-best gets its turn" do
    engine = engine_over(lows, candidate("other", 45, lane: :lows, group: :lows), settled: [ %w[low_days night] ])

    assert_equal %w[other], engine.shown.map(&:rule)
  end
end
