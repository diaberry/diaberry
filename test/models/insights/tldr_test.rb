require "test_helper"

# Every branch of the card, by string (SPEC §8.4.1). The card is the first
# thing on the tab and the only sentence some people will read, so the whole
# fixture set asserts the words rather than the numbers behind them.
class Insights::TldrTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)
  LOW = 70.0
  HIGH = 180.0

  # Every row carries a full day of readings, so the weighted aggregate equals
  # the row values and the fixtures can be read off the table. `low_hours` is
  # one hour per day, in order: that day's vector holds an hour below range.
  def rows_for(dates, pct_target:, pct_low: 0.0, pct_vlow: 0.0, avg: 150.0, sd: 51.0,
               sensor: 100.0, low_hours: [])
    dates.each_with_index.map do |date, index|
      hourly = Array.new(24) { [ 12, 120.0, 0.0, 0, 0 ] }
      hour = low_hours[index]
      hourly[hour] = [ 12, 60.0, 0.0, 12, 0 ] if hour

      DayStat.create!(day: date, readings_count: 288, expected_count: 288,
                      avg_mgdl: avg, sd_mgdl: sd, min_mgdl: 60, max_mgdl: 250,
                      pct_vlow: pct_vlow, pct_low: pct_low, pct_target: pct_target,
                      pct_high: [ 100.0 - pct_target - pct_low - pct_vlow, 0.0 ].max,
                      pct_vhigh: 0.0, sensor_pct: sensor,
                      range_low_mgdl: LOW, range_high_mgdl: HIGH, hourly: hourly)
    end
  end

  # `@context` is kept so the rail-agreement tests can read the same two
  # aggregates the card was built from.
  def card(current:, previous: nil, days: 14)
    DayStat.delete_all   # a test that builds two cards reuses the same dates
    window = Window.new(end_date: TODAY, days: days, today: TODAY)
    now = rows_for(window.to_a, **current)
    before = previous ? rows_for(window.previous.to_a, **previous) : []

    Insights::Tldr.new(context_for(window, now, before, days: days))
  end

  def context_for(window, now, before, days: 14)
    @context = Insights::Context.new(
      window: window, dates: window.to_a, stats: now, low: LOW, high: HIGH,
      units: Glucose::Units::MMOL, timezone: "UTC", readings: [],
      previous: Glucose::Aggregate.new(before, days: days), previous_stats: before)
  end

  def bar(tldr, key) = tldr.bars.find { it.key == key }

  # ---- F1: a real rise, and the lows moved -----------------------------

  test "more time in range, and the lows moved to the night" do
    tldr = card(current: { pct_target: 68.0, pct_low: 3.0, sd: 51.0, low_hours: [ 3, 3, 3 ] },
                previous: { pct_target: 60.0, pct_low: 3.0, sd: 52.5, low_hours: [ 14, 14, 14 ] })

    assert_equal :improvement, tldr.state
    assert_equal "Improvement", tldr.pill
    assert_equal "var(--green-500)", tldr.seal_fill
    assert_equal "More time in range than the 2 weeks before, but your lows moved to the night.",
                 tldr.headline
    assert_equal "68% of the last 2 weeks in range, up eight on the period before. " \
                 "All three lows between midnight and six.", tldr.facts

    assert_equal [ "68%", "↑8", :good ], [ bar(tldr, :tir).value, bar(tldr, :tir).delta, bar(tldr, :tir).tone ]
    assert_equal [ "3%", "—", :flat ], [ bar(tldr, :low).value, bar(tldr, :low).delta, bar(tldr, :low).tone ]
    assert_equal [ "34%", "↓1", :good ], [ bar(tldr, :cv).value, bar(tldr, :cv).delta, bar(tldr, :cv).tone ]
  end

  # ---- F2: time in range rose and so did the lows ----------------------

  test "lows can force a change on their own, and the lead still names the biggest move" do
    tldr = card(current: { pct_target: 68.0, pct_low: 6.0, sd: 51.0,
                           low_hours: [ 3, 3, 3, 3, 20, 20 ] },
                previous: { pct_target: 60.0, pct_low: 2.0, sd: 51.0, low_hours: [ 14, 14 ] })

    assert_equal :change, tldr.state, "four points more time low is a change, whatever the TIR did"
    assert_equal "Change", tldr.pill
    assert_equal "var(--status-amber)", tldr.seal_fill
    assert_equal "More time in range than the 2 weeks before, and your lows moved to the night.",
                 tldr.headline
    assert_equal "68% of the last 2 weeks in range, up eight on the period before. " \
                 "Four of your six lows were between midnight and six.", tldr.facts

    assert_equal [ "6%", "↑4", :warn ], [ bar(tldr, :low).value, bar(tldr, :low).delta, bar(tldr, :low).tone ]
    assert_equal :good, bar(tldr, :tir).tone
  end

  # ---- F3: nothing moved -----------------------------------------------

  test "nothing crossed a threshold, and the lows are spread through the day" do
    tldr = card(current: { pct_target: 64.0, pct_low: 2.0, sd: 48.0, low_hours: [ 3, 8, 14, 20 ] },
                previous: { pct_target: 63.0, pct_low: 2.0, sd: 49.5 })

    assert_equal :stable, tldr.state
    assert_equal "Stable", tldr.pill
    assert_equal "var(--ink-400)", tldr.seal_fill
    assert_equal "About the same as the 2 weeks before, and your lows are spread through the day.",
                 tldr.headline
    assert_equal "64% of the last 2 weeks in range, up one on the period before. " \
                 "One of your four lows was between midnight and six.", tldr.facts
  end

  # ---- F4: the sensor was off ------------------------------------------

  test "under seventy percent sensor wear the card says so and shows no word" do
    tldr = card(current: { pct_target: 64.0, pct_low: 2.0, sd: 48.0, sensor: 55.0,
                           low_hours: [ 3, 8, 14, 20 ] },
                previous: { pct_target: 63.0, pct_low: 2.0, sd: 49.5 })

    assert_equal :cant_say, tldr.state
    assert_nil tldr.pill
    assert_equal "var(--ink-400)", tldr.seal_fill
    assert_equal "We can't say much about this period: your sensor was off 45% of the time.",
                 tldr.headline
    assert_equal "Everything below is built on the days we could see.", tldr.facts
    assert_equal 3, tldr.bars.length, "the bars still render: they are what we could see"
  end

  test "under seven days of data the card says the same thing" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 },
                days: 6)

    assert_equal :cant_say, tldr.state
    assert_nil tldr.pill
  end

  # ---- F5: nothing before ----------------------------------------------

  test "a first period has nothing to compare with, so it compares with nothing" do
    tldr = card(current: { pct_target: 68.0, pct_low: 3.0, sd: 51.0, low_hours: [ 3, 3, 3 ] })

    assert_equal :no_before, tldr.state
    assert_nil tldr.pill
    assert_equal "var(--ink-400)", tldr.seal_fill
    assert_equal "Nothing to compare this period with yet.", tldr.headline
    assert_equal "68% of the last 2 weeks in range. All three lows between midnight and six.",
                 tldr.facts
    assert_equal [ "—", "—", "—" ], tldr.bars.map(&:delta)
    assert_equal [ :flat, :flat, :flat ], tldr.bars.map(&:tone)
    assert_equal [ "68%", "3%", "34%" ], tldr.bars.map(&:value), "the numbers themselves still show"
  end

  # ---- F6: steadier, no lows -------------------------------------------

  test "steadier leads on its own, and no lows at all says so" do
    tldr = card(current: { pct_target: 66.0, pct_low: 3.0, sd: 45.0 },
                previous: { pct_target: 65.0, pct_low: 3.0, sd: 54.0 })

    assert_equal :improvement, tldr.state
    assert_equal "Steadier than the 2 weeks before, with no lows at all.", tldr.headline
    assert_equal "66% of the last 2 weeks in range, up one on the period before. " \
                 "Nothing under 3.9 mmol/L.", tldr.facts
    assert_equal [ "30%", "↓6", :good ], [ bar(tldr, :cv).value, bar(tldr, :cv).delta, bar(tldr, :cv).tone ]
  end

  # ---- F7: the tie -----------------------------------------------------

  test "two inputs that crossed by the same multiple: steadiness leads" do
    # avg 100 makes the pooled CV exactly the SD, so the two deltas are exactly
    # four points and three points and the tie is a real tie.
    tldr = card(current: { pct_target: 68.0, avg: 100.0, sd: 30.0 },
                previous: { pct_target: 65.0, avg: 100.0, sd: 34.0 })

    assert_equal :improvement, tldr.state
    assert_equal "Steadier than the 2 weeks before, with no lows at all.", tldr.headline
  end

  test "the lead is the biggest move, not the goodness of it" do
    # Ten points more time in range (ratio 3.3) against two points more time
    # low (ratio 1.0): the lows forced the state, time in range leads the
    # sentence, and the clause still names the lows.
    tldr = card(current: { pct_target: 70.0, pct_low: 5.0, sd: 51.0, low_hours: [ 3 ] },
                previous: { pct_target: 60.0, pct_low: 3.0, sd: 51.0 })

    assert_equal :change, tldr.state
    assert_equal "More time in range than the 2 weeks before, and your lows moved to the night.",
                 tldr.headline
  end

  test "fewer lows leads when it is the only thing that crossed" do
    tldr = card(current: { pct_target: 64.0, pct_low: 1.0, sd: 51.0 },
                previous: { pct_target: 63.0, pct_low: 4.0, sd: 51.0, low_hours: [ 3, 3 ] })

    assert_equal :improvement, tldr.state
    assert_equal "Fewer lows than the 2 weeks before, with no lows at all.", tldr.headline
  end

  test "more time low leads and reads as a change" do
    tldr = card(current: { pct_target: 64.0, pct_low: 5.0, sd: 51.0, low_hours: [ 3, 3 ] },
                previous: { pct_target: 63.0, pct_low: 1.0, sd: 51.0 })

    assert_equal :change, tldr.state
    assert_equal "More time low than the 2 weeks before, and your lows moved to the night.",
                 tldr.headline
  end

  test "less time in range reads as a change and says which way" do
    tldr = card(current: { pct_target: 55.0, pct_low: 2.0, sd: 51.0 },
                previous: { pct_target: 65.0, pct_low: 2.0, sd: 51.0 })

    assert_equal :change, tldr.state
    assert_equal "Less time in range than the 2 weeks before, with no lows at all.", tldr.headline
    assert_equal "55% of the last 2 weeks in range, down ten on the period before. " \
                 "Nothing under 3.9 mmol/L.", tldr.facts
  end

  test "more up and down reads as a change" do
    tldr = card(current: { pct_target: 64.0, avg: 100.0, sd: 40.0 },
                previous: { pct_target: 63.0, avg: 100.0, sd: 34.0 })

    assert_equal :change, tldr.state
    assert_equal "More up and down than the 2 weeks before, with no lows at all.", tldr.headline
  end

  # ---- the lows clause, in detail --------------------------------------

  test "lows that stayed where they were are still there, not moved" do
    tldr = card(current: { pct_target: 64.0, pct_low: 2.0, sd: 48.0, low_hours: [ 3, 3, 3 ] },
                previous: { pct_target: 63.0, pct_low: 2.0, sd: 48.0, low_hours: [ 2, 4, 5 ] })

    assert_equal "About the same as the 2 weeks before, and your lows are still in the night.",
                 tldr.headline
  end

  test "one low before is not a habit to have moved away from" do
    tldr = card(current: { pct_target: 64.0, pct_low: 2.0, sd: 48.0, low_hours: [ 3, 3, 3 ] },
                previous: { pct_target: 63.0, pct_low: 2.0, sd: 48.0, low_hours: [ 3 ] })

    assert_equal "About the same as the 2 weeks before, and your lows moved to the night.",
                 tldr.headline
  end

  test "an improvement says but, everything else says and" do
    improving = card(current: { pct_target: 68.0, pct_low: 3.0, sd: 51.0, low_hours: [ 3, 3 ] },
                     previous: { pct_target: 60.0, pct_low: 3.0, sd: 51.0, low_hours: [ 14, 14 ] })
    stable = card(current: { pct_target: 64.0, pct_low: 3.0, sd: 51.0, low_hours: [ 3, 3 ] },
                  previous: { pct_target: 63.0, pct_low: 3.0, sd: 51.0, low_hours: [ 14, 14 ] })

    assert_includes improving.headline, ", but your lows moved to the night."
    assert_includes stable.headline, ", and your lows moved to the night."
  end

  test "a day's part is the part holding the most of its lows, ties to the earlier one" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)
    # One day, four lows before six and four in the evening: the tie goes to
    # the night, which is the earlier part.
    hourly = rows.first.hourly.dup
    hourly[3] = [ 12, 60.0, 0.0, 4, 0 ]
    hourly[20] = [ 12, 60.0, 0.0, 4, 0 ]
    rows.first.update!(hourly: hourly)

    assert_equal "The one low was between midnight and six.",
                 Insights::Tldr.new(context_for(window, rows, [])).facts.split(". ").last
  end

  # The card's lows sentence and `overnight_lows`' title are word for word the
  # same when the lows are overnight, and the row is the one you can open.
  test "the card gives up its lows sentence when the row below repeats it" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)
    hourly = rows.first.hourly.dup
    hourly[3] = [ 12, 60.0, 0.0, 4, 0 ]
    rows.first.update!(hourly: hourly)
    context = context_for(window, rows, [])

    said = Insights::Tldr.new(context).facts
    quiet = Insights::Tldr.new(context, shown_rules: %w[overnight_lows]).facts

    assert_includes said, "between midnight and six"
    assert_not_includes quiet, "between midnight and six"
    assert_equal said.split(". ").first, quiet.chomp("."),
                 "only the lows sentence goes; the numbers stay"
    assert_not quiet.end_with?(" "), "and no trailing space where it was"
  end

  test "the card keeps its lows sentence when the row is about a different part of the day" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)
    hourly = rows.first.hourly.dup
    hourly[20] = [ 12, 60.0, 0.0, 4, 0 ]
    rows.first.update!(hourly: hourly)

    facts = Insights::Tldr.new(context_for(window, rows, []), shown_rules: %w[overnight_lows]).facts

    assert_includes facts, "between five and midnight"
  end

  test "a day whose vector was never computed is not a low day" do
    tldr = card(current: { pct_target: 64.0, pct_low: 8.0, sd: 48.0, low_hours: [ 3, 3, 3 ] },
                previous: { pct_target: 63.0, pct_low: 8.0, sd: 48.0 })
    @context.day_stats.each { it.update_column(:hourly, nil) }

    assert_equal :stable, tldr.state
    assert_includes tldr.headline, "with no lows at all."
    assert_includes tldr.facts, "Nothing under 3.9 mmol/L."
  end

  # ---- the bars --------------------------------------------------------

  test "the three bars are labelled the way a person would say them" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 })

    assert_equal [ "Time in range", "Time low", "Ups and downs" ], tldr.bars.map(&:label)
    assert_equal [ "var(--green-500)", "var(--coral-500)", "var(--blue-500)" ],
                 tldr.bars.map(&:fill)
  end

  test "each bar's width is its own scale, and never zero" do
    tldr = card(current: { pct_target: 64.0, pct_low: 2.0, avg: 100.0, sd: 30.0 },
                previous: { pct_target: 63.0, pct_low: 2.0, avg: 100.0, sd: 30.0 })

    assert_in_delta 64.0, bar(tldr, :tir).width, 1e-9
    assert_in_delta 20.0, bar(tldr, :low).width, 1e-9, "ten points of time low fills the track"
    assert_in_delta 50.0, bar(tldr, :cv).width, 1e-9, "sixty points of CV fills the track"
  end

  test "a bar with nothing behind it reads as a dash" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, sd: 48.0)
    rows.each { it.update!(avg_mgdl: nil, sd_mgdl: nil) }

    tldr = Insights::Tldr.new(context_for(window, rows, []))

    assert_equal "—", bar(tldr, :cv).value
    assert_equal "—", bar(tldr, :cv).delta
  end

  test "a delta under one point is a dash rather than a rounded nothing" do
    tldr = card(current: { pct_target: 64.4, pct_low: 2.0, sd: 48.0 },
                previous: { pct_target: 64.0, pct_low: 2.0, sd: 48.0 })

    assert_equal "—", bar(tldr, :tir).delta
    assert_equal :flat, bar(tldr, :tir).tone
  end

  # ---- the rail says the same thing (SPEC §8.4.1) -----------------------

  test "the card's first bar and the rail's time-in-range chip agree" do
    [ [ 68.0, 60.0 ], [ 55.0, 65.0 ], [ 64.0, 61.0 ], [ 70.0, 64.0 ] ].each do |now, before|
      DayStat.delete_all
      tldr = card(current: { pct_target: now, sd: 48.0 }, previous: { pct_target: before, sd: 48.0 })
      chip = Rail::Chip.for(:tir, aggregate: @context.aggregate, previous: @context.previous_aggregate,
                            units: Glucose::Units::MMOL)

      next if chip.unchanged?   # the chip's own epsilon is two points, the card's is one
      assert_equal chip.text.delete("+−"), bar(tldr, :tir).delta.delete("↑↓"),
                   "#{now} against #{before}"
    end
  end

  test "the rail's Variability tile and the card's third bar are the same number" do
    tldr = card(current: { pct_target: 64.0, avg: 100.0, sd: 34.0 },
                previous: { pct_target: 63.0, avg: 100.0, sd: 30.0 })
    rail = Rail.new(@context.aggregate, units: Glucose::Units::MMOL,
                    previous: @context.previous_aggregate, low: LOW, high: HIGH)

    assert_equal "#{rail.cv}%", bar(tldr, :cv).value
    assert_equal rail.chip(:variability).text.delete("+−"), bar(tldr, :cv).delta.delete("↑↓")
  end

  # ---- the seal's label ------------------------------------------------

  test "the seal is labelled by its word, or neutrally when there is none" do
    with_word = card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 })
    without = card(current: { pct_target: 64.0, sd: 48.0 })

    assert_equal "Stable", with_word.aria_label
    assert_equal "How this period compares", without.aria_label
  end
end
