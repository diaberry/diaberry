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
  # aggregates the card was built from. `current_days` and `previous_days` give
  # rows to only the most recent that many days of each period, and
  # `skip_current` leaves named dates without a row.
  def card(current:, previous: nil, days: 14, current_days: nil, previous_days: nil, skip_current: [],
           units: Glucose::Units::MMOL)
    DayStat.delete_all   # a test that builds two cards reuses the same dates
    Current.history = nil   # and the first day with readings moves with them
    window = Window.new(end_date: TODAY, days: days, today: TODAY)
    now = rows_for((window.to_a - skip_current).last(current_days || days), **current)
    before = previous ? rows_for(window.previous.to_a.last(previous_days || days), **previous) : []

    Insights::Tldr.new(context_for(window, now, before, days: days, units: units))
  end

  # A period before that is as full as the one it is compared with and says
  # nothing new, for tests about the grey line that need a card that compares.
  def steady_before(window) = rows_for(window.previous.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)

  def context_for(window, now, before, days: 14, units: Glucose::Units::MMOL)
    @context = Insights::Context.new(
      window: window, dates: window.to_a, stats: now, low: LOW, high: HIGH,
      units: units, zones: "UTC", readings: [],
      previous: Glucose::Aggregate.new(before, days: days), previous_stats: before)
  end

  def part(tldr, key) = tldr.parts.find { it.key == key }

  # ---- the state and the words: what moved, and how much in time ---------

  test "more time in range says how much of the day that is, and the grey line says where the lows were" do
    tldr = card(current: { pct_target: 68.0, pct_low: 3.0, sd: 51.0, low_hours: [ 3, 3, 3 ] },
                previous: { pct_target: 60.0, pct_low: 3.0, sd: 52.5, low_hours: [ 14, 14, 14 ] })

    assert_equal :improvement, tldr.state
    assert_equal "Improvement", tldr.pill
    assert_equal "var(--green-500)", tldr.seal_fill
    assert_equal "More time in range than the 2 weeks before, about two hours more each day.",
                 tldr.headline
    assert_equal "All three low days were between 12 and 6 am.", tldr.facts

    assert_equal [ "68%", 8, :good ], [ part(tldr, :tir).value, part(tldr, :tir).delta, part(tldr, :tir).tone ]
    assert_equal [ "29%", -8, :good ], [ part(tldr, :high).value, part(tldr, :high).delta, part(tldr, :high).tone ]
    assert_equal [ "3%", nil, nil ], [ part(tldr, :low).value, part(tldr, :low).delta, part(tldr, :low).tone ]
  end

  test "lows lead, and can force a change on their own, even when time in range rose by more" do
    tldr = card(current: { pct_target: 68.0, pct_low: 6.0, sd: 51.0,
                           low_hours: [ 3, 3, 3, 3, 20, 20 ] },
                previous: { pct_target: 60.0, pct_low: 2.0, sd: 51.0, low_hours: [ 14, 14 ] })

    assert_equal :change, tldr.state, "four points more time low is a change, whatever the TIR did"
    assert_equal "Change", tldr.pill
    assert_equal "var(--status-amber)", tldr.seal_fill
    assert_equal "More time low than the 2 weeks before, about an hour a day more below range.",
                 tldr.headline
    assert_equal "6% of your time was low. The usual goal is under 4%.", tldr.facts,
                 "6% is over the goal, which the card says in place of when the lows were"

    assert_equal [ "6%", 4, :warn ], [ part(tldr, :low).value, part(tldr, :low).delta, part(tldr, :low).tone ]
    assert_equal :good, part(tldr, :tir).tone, "time in range still shows its own good news"
  end

  test "ten points more in range and two more low: the lows still lead" do
    tldr = card(current: { pct_target: 70.0, pct_low: 5.0, sd: 51.0, low_hours: [ 3 ] },
                previous: { pct_target: 60.0, pct_low: 3.0, sd: 51.0 })

    assert_equal :change, tldr.state
    assert_equal "More time low than the 2 weeks before, about 30 minutes a day more below range.",
                 tldr.headline
  end

  test "nothing crossed says where the person stands, in time" do
    tldr = card(current: { pct_target: 64.0, pct_low: 2.0, sd: 48.0, low_hours: [ 3, 8, 14, 20 ] },
                previous: { pct_target: 63.0, pct_low: 2.0, sd: 49.5 })

    assert_equal :stable, tldr.state
    assert_equal "Stable", tldr.pill
    assert_equal "var(--ink-400)", tldr.seal_fill
    assert_equal "About the same as the 2 weeks before, in range about 15 and a half hours a day.",
                 tldr.headline
    assert_equal "The four low days were spread through the day.", tldr.facts
  end

  test "time in range down, most of the lost time went high" do
    tldr = card(current: { pct_target: 55.0, pct_low: 2.0, sd: 51.0 },
                previous: { pct_target: 65.0, pct_low: 2.0, sd: 51.0 })

    assert_equal :change, tldr.state
    assert_equal "Less time in range than the 2 weeks before, " \
                 "about two and a half hours a day more above range.", tldr.headline
    assert_equal "Nothing under 3.9 mmol/L.", tldr.facts
  end

  # Lows at two points or more lead on their own, so this lead is the narrow
  # band under that: three to four points of time in range lost, with the lows
  # up by more than the highs but by less than two.
  test "time in range down, most of the lost time went low" do
    tldr = card(current: { pct_target: 61.2, pct_low: 3.8, sd: 51.0, low_hours: [ 3 ] },
                previous: { pct_target: 64.4, pct_low: 2.0, sd: 51.0 })

    assert_equal :change, tldr.state
    assert_equal "Less time in range than the 2 weeks before, " \
                 "about 30 minutes a day more below range.", tldr.headline
  end

  test "fewer lows leads when it is the only thing that crossed" do
    tldr = card(current: { pct_target: 64.0, pct_low: 1.0, sd: 51.0 },
                previous: { pct_target: 63.0, pct_low: 4.0, sd: 51.0, low_hours: [ 3, 3 ] })

    assert_equal :improvement, tldr.state
    assert_equal "Fewer lows than the 2 weeks before, about 40 minutes a day less below range.",
                 tldr.headline
  end

  test "two moves that crossed by the same multiple: time in range leads" do
    # Three points of time in range against a threshold of three, and two
    # points of lows against a threshold of two: the same size of news.
    tldr = card(current: { pct_target: 66.0, pct_low: 1.0, sd: 51.0 },
                previous: { pct_target: 63.0, pct_low: 3.0, sd: 51.0, low_hours: [ 3, 3, 3 ] })

    assert_equal :improvement, tldr.state
    assert_equal "More time in range than the 2 weeks before, about 40 minutes more each day.",
                 tldr.headline
  end

  test "of two good moves, the one that crossed by the bigger multiple leads" do
    # Four points of time in range is 1.3 times its threshold; four points
    # fewer lows is twice its own.
    tldr = card(current: { pct_target: 67.0, pct_low: 0.0, sd: 51.0 },
                previous: { pct_target: 63.0, pct_low: 4.0, sd: 51.0, low_hours: [ 3, 3 ] })

    assert_equal "Fewer lows than the 2 weeks before, about an hour a day less below range.",
                 tldr.headline
  end

  test "a quiet period with almost no time in range does not say it is in range for nothing" do
    barely = card(current: { pct_target: 0.6, pct_low: 0.0, sd: 51.0 },
                  previous: { pct_target: 0.6, pct_low: 0.0, sd: 51.0 })
    some = card(current: { pct_target: 0.7, pct_low: 0.0, sd: 51.0 },
                previous: { pct_target: 0.7, pct_low: 0.0, sd: 51.0 })

    assert_equal "About the same as the 2 weeks before.", barely.headline
    assert_equal "About the same as the 2 weeks before, in range about 10 minutes a day.", some.headline
  end

  test "a period whose only change is ups and downs reads Stable" do
    # Nine points of CV either way is more than twice the old threshold; the
    # card no longer reads it, and the rail's Variability tile still does.
    steadier = card(current: { pct_target: 66.0, pct_low: 3.0, avg: 100.0, sd: 25.0 },
                    previous: { pct_target: 66.0, pct_low: 3.0, avg: 100.0, sd: 34.0 })
    choppier = card(current: { pct_target: 66.0, pct_low: 3.0, avg: 100.0, sd: 43.0 },
                    previous: { pct_target: 66.0, pct_low: 3.0, avg: 100.0, sd: 34.0 })

    [ steadier, choppier ].each do |tldr|
      assert_equal :stable, tldr.state
      assert_equal "About the same as the 2 weeks before, in range about 16 hours a day.", tldr.headline
    end
  end

  # ---- not enough to compare, and the real reason ----------------------

  test "five days of perfect wear is too few days, and never blames the sensor" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 }, current_days: 5,
                previous: { pct_target: 63.0, sd: 48.0 })

    assert_equal :cant_compare, tldr.state
    assert_equal :few_days, tldr.reason
    assert_nil tldr.pill
    assert_equal "var(--ink-400)", tldr.seal_fill
    assert_equal "Not enough to compare with the 2 weeks before.", tldr.headline
    assert_equal "Diaberry has only five days of readings in this period.", tldr.facts
    assert_not_includes tldr.facts, "sensor"
  end

  test "one day of readings says day, not days" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 }, current_days: 1,
                previous: { pct_target: 63.0, sd: 48.0 })

    assert_equal "Diaberry has only one day of readings in this period.", tldr.facts
  end

  test "a window shorter than seven days is too few days whatever it holds" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 },
                days: 6)

    assert_equal :few_days, tldr.reason
    assert_equal "Not enough to compare with the 6 days before.", tldr.headline
    assert_equal "Diaberry has only six days of readings in this period.", tldr.facts
  end

  test "enough days with the sensor off says so, with how much" do
    tldr = card(current: { pct_target: 64.0, pct_low: 2.0, sd: 48.0, sensor: 55.0,
                           low_hours: [ 3, 8, 14, 20 ] },
                previous: { pct_target: 63.0, pct_low: 2.0, sd: 49.5 })

    assert_equal :cant_compare, tldr.state
    assert_equal :sensor_this, tldr.reason
    assert_nil tldr.pill
    assert_equal "Not enough to compare with the 2 weeks before.", tldr.headline
    assert_equal "Your sensor was off 45% of the last 2 weeks.", tldr.facts
    assert_equal [ "64%", "34%", "2%" ], tldr.parts.map(&:value), "the numbers still show: they are what we could see"
    assert_equal [ nil, nil, nil ], tldr.parts.map(&:delta), "and none of them claims to have moved"
  end

  # `Glucose::Aggregate#sensor_pct` used to average the days that have a row,
  # so eight perfect days in a fortnight read as perfect wear. The card and the
  # rail now say one number, and it is this one.
  test "sensor wear counts every day of the window, and a day with no row counts as none" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 }, current_days: 8,
                previous: { pct_target: 63.0, sd: 48.0 })

    assert_in_delta 800.0 / 14, @context.aggregate.sensor_pct, 0.001, "the rail says what the card says"
    assert_equal :sensor_this, tldr.reason
    assert_equal "Your sensor was off 43% of the last 2 weeks.", tldr.facts
  end

  test "a new account's first nine days are not blamed on the sensor" do
    # Nine full days and nothing before them: the five days before the account
    # began were not a sensor that was off.
    tldr = card(current: { pct_target: 64.0, sd: 48.0 }, current_days: 9)

    assert_equal :cant_compare, tldr.state
    assert_equal :nothing_before, tldr.reason
    assert_equal "There's nothing from the 2 weeks before to compare with.", tldr.facts
    assert_not_includes tldr.facts, "sensor"
    assert_equal 100.0, @context.aggregate.sensor_pct
  end

  test "an account that began part-way through the period before is not called sensor-thin" do
    # Eight full days in the fortnight before, the six earlier ones before the
    # account had a sensor in Diaberry.
    tldr = card(current: { pct_target: 64.0, sd: 48.0 },
                previous: { pct_target: 63.0, sd: 48.0 }, previous_days: 8)

    assert_nil tldr.reason
  end

  test "a period before with a real hole in it, after the account began, is sensor-thin" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    DayStat.delete_all
    Current.history = nil
    # Seven days at the start of the previous fortnight, then six empty ones
    # inside the account's history, then the last day: wear is 8 of 14 days.
    before = rows_for(window.previous.to_a.first(7) + [ window.previous.to_a.last ],
                      pct_target: 63.0, sd: 48.0)
    now = rows_for(window.to_a, pct_target: 64.0, sd: 48.0)

    tldr = Insights::Tldr.new(context_for(window, now, before))

    assert_equal :sensor_before, tldr.reason
  end

  test "today is left out of the wear only when it has no row yet" do
    # Ten days at 95% ending yesterday: 73% over the thirteen days that have
    # happened, 68% if the hours that have not happened counted against it.
    yet = card(current: { pct_target: 64.0, sd: 48.0, sensor: 95.0 },
               skip_current: [ TODAY ], current_days: 10,
               previous: { pct_target: 63.0, sd: 48.0 })
    # The same ten days with a hole yesterday and today present: a real
    # missing day, which counts.
    hole = card(current: { pct_target: 64.0, sd: 48.0, sensor: 95.0 },
                skip_current: [ TODAY - 1 ], current_days: 10,
                previous: { pct_target: 63.0, sd: 48.0 })

    assert_nil yet.reason
    assert_equal :sensor_this, hole.reason
  end

  test "nothing before says so" do
    tldr = card(current: { pct_target: 68.0, pct_low: 3.0, sd: 51.0, low_hours: [ 3, 3, 3 ] })

    assert_equal :cant_compare, tldr.state
    assert_equal :nothing_before, tldr.reason
    assert_nil tldr.pill
    assert_equal "Not enough to compare with the 2 weeks before.", tldr.headline
    assert_equal "There's nothing from the 2 weeks before to compare with.", tldr.facts
    assert_equal [ nil, nil, nil ], tldr.parts.map(&:delta)
    assert_equal [ nil, nil, nil ], tldr.parts.map(&:tone)
    assert_equal [ "68%", "29%", "3%" ], tldr.parts.map(&:value), "the numbers themselves still show"
  end

  test "a period before with the sensor off is not something to compare with" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 },
                previous: { pct_target: 63.0, sd: 48.0, sensor: 50.0 })

    assert_equal :sensor_before, tldr.reason
    assert_equal "Your sensor was off a lot in the 2 weeks before.", tldr.facts
  end

  test "eight days before at half wear is the sensor, not the days" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 },
                previous: { pct_target: 63.0, sd: 48.0, sensor: 50.0 }, previous_days: 8)

    assert_equal :sensor_before, tldr.reason
    assert_equal "Your sensor was off a lot in the 2 weeks before.", tldr.facts
  end

  # An account 18 days old has four days before its last fortnight. Those are
  # days Diaberry does not have, not days the sensor missed.
  test "a new account with a few days before says what it has and what it needs, never the sensor" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 },
                previous: { pct_target: 63.0, sd: 48.0 }, previous_days: 4)

    assert_equal :cant_compare, tldr.state
    assert_equal :few_days_before, tldr.reason
    assert_nil tldr.pill
    assert_equal "Not enough to compare with the 2 weeks before.", tldr.headline
    assert_equal [ "Diaberry has only four days from the 2 weeks before. It needs seven to compare." ],
                 tldr.fact_sentences, "one unit: apart, the two take three lines on a phone"
    assert_equal "Diaberry has only four days from the 2 weeks before. It needs seven to compare.", tldr.facts
    assert_not_includes tldr.facts, "sensor"
  end

  test "one day before says day, not days" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 },
                previous: { pct_target: 63.0, sd: 48.0 }, previous_days: 1)

    assert_equal :few_days_before, tldr.reason
    assert_equal "Diaberry has only one day from the 2 weeks before. It needs seven to compare.", tldr.facts
  end

  test "six days before are too few and seven are enough" do
    six = card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 }, previous_days: 6)
    seven = card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 }, previous_days: 7)

    assert_equal :few_days_before, six.reason
    assert_nil seven.reason
  end

  test "the checks run in order: this period's days, this period's sensor, anything before, days before, the sensor before" do
    all_bad = { current: { pct_target: 64.0, sd: 48.0, sensor: 40.0 },
                previous: { pct_target: 63.0, sd: 48.0, sensor: 40.0 } }

    assert_equal :few_days, card(**all_bad, current_days: 3).reason
    assert_equal :sensor_this, card(**all_bad).reason
    assert_equal :nothing_before, card(current: { pct_target: 64.0, sd: 48.0 }).reason
    assert_equal :few_days_before, card(current: { pct_target: 64.0, sd: 48.0 },
                                        previous: { pct_target: 63.0, sd: 48.0, sensor: 40.0 },
                                        previous_days: 3).reason
    assert_equal :sensor_before, card(current: { pct_target: 64.0, sd: 48.0 },
                                      previous: { pct_target: 63.0, sd: 48.0, sensor: 40.0 }).reason
    assert_nil card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 }).reason
  end

  # ---- the grey line ----------------------------------------------------

  test "no lows at all says so on the grey line" do
    tldr = card(current: { pct_target: 66.0, pct_low: 3.0, sd: 45.0 },
                previous: { pct_target: 65.0, pct_low: 3.0, sd: 54.0 })

    assert_equal "Nothing under 3.9 mmol/L.", tldr.facts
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

    assert_equal "The one low day was between 12 and 6 am.",
                 Insights::Tldr.new(context_for(window, rows, steady_before(window))).facts
  end

  # The card's lows sentence and `overnight_lows`' title are word for word the
  # same when the lows are overnight, and the row is the one you can open.
  test "the card gives up its lows sentence when the row below repeats it" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)
    hourly = rows.first.hourly.dup
    hourly[3] = [ 12, 60.0, 0.0, 4, 0 ]
    rows.first.update!(hourly: hourly)
    context = context_for(window, rows, steady_before(window))

    assert_includes Insights::Tldr.new(context).facts, "between 12 and 6 am"
    assert_nil Insights::Tldr.new(context, shown_rules: %w[overnight_lows]).facts,
               "the grey line is gone, not empty"
  end

  test "the card keeps its lows sentence when the row is about a different part of the day" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)
    hourly = rows.first.hourly.dup
    hourly[20] = [ 12, 60.0, 0.0, 4, 0 ]
    rows.first.update!(hourly: hourly)

    facts = Insights::Tldr.new(context_for(window, rows, steady_before(window)), shown_rules: %w[overnight_lows]).facts

    assert_includes facts, "between 5 pm and 12 am"
  end

  test "no lows is still said when the overnight row is shown, because that row is not" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, sd: 48.0)

    facts = Insights::Tldr.new(context_for(window, rows, steady_before(window)), shown_rules: %w[overnight_lows]).facts

    assert_equal "Nothing under 3.9 mmol/L.", facts
  end

  # The partial, rendered, because "no line" is a property of the markup: an
  # empty element would still hold a 6px gap open.
  test "when there is no grey line the card draws no element for it" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)
    hourly = rows.first.hourly.dup
    hourly[3] = [ 12, 60.0, 0.0, 4, 0 ]
    rows.first.update!(hourly: hourly)
    context = context_for(window, rows, steady_before(window))

    quiet = ApplicationController.render(partial: "patterns/tldr",
                                         locals: { tldr: Insights::Tldr.new(context, shown_rules: %w[overnight_lows]) })
    said = ApplicationController.render(partial: "patterns/tldr",
                                        locals: { tldr: Insights::Tldr.new(context) })

    assert_not_includes quiet, "tldr__facts"
    assert_includes said, "tldr__facts"
  end

  # ---- the lows sentence: days are counted, in the reader's clock ------

  # A period that moved nothing and has no time low or very low to speak of, so
  # the grey line is the timing sentence. `low_hours` is one hour per day.
  def steady(low_hours:, **current)
    shares = { pct_target: 64.0, pct_low: 2.0, pct_vlow: 0.0, sd: 48.0 }.merge(current)
    card(current: shares.merge(low_hours: low_hours), previous: shares)
  end

  test "one low day, both low days, all of them" do
    assert_equal "The one low day was between 11 am and 5 pm.", steady(low_hours: [ 14 ]).facts
    assert_equal "Both low days were between 11 am and 5 pm.", steady(low_hours: [ 14, 15 ]).facts
    assert_equal "All three low days were between 11 am and 5 pm.", steady(low_hours: [ 14, 15, 16 ]).facts
    assert_equal "All twelve low days were between 11 am and 5 pm.", steady(low_hours: [ 14 ] * 12).facts
    assert_equal "All 13 low days were between 11 am and 5 pm.", steady(low_hours: [ 14 ] * 13).facts
  end

  test "most of the low days in one part: a count of them" do
    assert_equal "Two of your three low days were between 12 and 6 am.", steady(low_hours: [ 3, 3, 14 ]).facts
    assert_equal "Four of your six low days were between 12 and 6 am.",
                 steady(low_hours: [ 3, 3, 3, 3, 20, 20 ]).facts
    assert_equal "Eleven of your twelve low days were between 5 pm and 12 am.",
                 steady(low_hours: [ 20 ] * 11 + [ 3 ]).facts
  end

  # "One of your two low days was between 12 and 6 am" was as true of the other
  # one. A part is named only when more than half of the low days are in it:
  # one in two and a 2-2 split name none, and the card says they were spread.
  test "no part holding more than half of the low days is named" do
    assert_equal "The two low days were spread through the day.", steady(low_hours: [ 3, 14 ]).facts
    assert_equal "The four low days were spread through the day.", steady(low_hours: [ 3, 8, 14, 20 ]).facts
    assert_equal "The four low days were spread through the day.", steady(low_hours: [ 3, 3, 14, 14 ]).facts,
                 "half, twice, is a tie and not a part"
    assert_equal "The four low days were spread through the day.", steady(low_hours: [ 3, 3, 14, 20 ]).facts,
                 "half is not more than half"
  end

  test "lows spread through the day are said even when the overnight row is shown" do
    # The row speaks for lows that are overnight. These are one at night and one
    # at 14:00: the tie lands on the night, but the night is not what they were.
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)
    night = rows.first.hourly.dup
    night[3] = [ 12, 60.0, 0.0, 4, 0 ]
    rows.first.update!(hourly: night)
    afternoon = rows.second.hourly.dup
    afternoon[14] = [ 12, 60.0, 0.0, 4, 0 ]
    rows.second.update!(hourly: afternoon)

    facts = Insights::Tldr.new(context_for(window, rows, steady_before(window)), shown_rules: %w[overnight_lows]).facts

    assert_equal "The two low days were spread through the day.", facts
  end

  test "the hours are the whole part of the day, and follow the account's clock" do
    Current.user = create_user(clock: "24h")

    assert_equal "Both low days were between 11:00 and 17:00.", steady(low_hours: [ 14, 15 ]).facts
    assert_equal "The one low day was between 17:00 and 24:00.", steady(low_hours: [ 20 ]).facts

    from, to = Clock.hour_pair(11, 17)
    assert_equal [ "11:00", "17:00" ], [ from, to ]
  end

  # ---- the safety line: too much of the time low -----------------------

  test "more than the usual goal of time low is said, with the goal" do
    tldr = steady(low_hours: [ 14 ], pct_low: 9.0)

    assert_equal :stable, tldr.state
    assert_equal [ "9% of your time was low.", "The usual goal is under 4%." ], tldr.fact_sentences
    assert_equal "9% of your time was low. The usual goal is under 4%.", tldr.facts
  end

  test "more than the usual goal under 3.0 is said, and is the one that wins" do
    very = steady(low_hours: [ 14 ], pct_low: 1.0, pct_vlow: 2.0)
    both = steady(low_hours: [ 14 ], pct_low: 6.0, pct_vlow: 2.0)

    expected = [ "2% of your time was under 3.0\u00a0mmol/L.", "The usual goal is under 1%." ]
    assert_equal expected, very.fact_sentences
    assert_equal [ "2% of your time was under 3.0 mmol/L. The usual goal is under 1%." ],
                 [ very.facts.tr("\u00a0", " ") ]
    assert_equal expected, both.fact_sentences, "both over: the more serious one is the one said"
  end

  test "the usual goals are in the words as they are in the rule" do
    assert_equal "The usual goal is under #{Insights::Thresholds::TLDR_LOW_GOAL}%.",
                 steady(low_hours: [ 14 ], pct_low: 9.0).fact_sentences.last
    assert_equal "The usual goal is under #{Insights::Thresholds::TLDR_VLOW_GOAL}%.",
                 steady(low_hours: [ 14 ], pct_vlow: 3.0).fact_sentences.last
  end

  test "the share is compared as the sentence prints it, so the card never quotes a goal it has met" do
    four = steady(low_hours: [ 14 ], pct_low: 3.0, pct_vlow: 1.4)       # 4.4% low, 1.4% under 3.0
    five = steady(low_hours: [ 14 ], pct_low: 4.6)                       # prints as 5%
    one = steady(low_hours: [ 14 ], pct_low: 3.0, pct_vlow: 1.6)        # prints as 2% under 3.0

    assert_equal [ "The one low day was between 11 am and 5 pm." ], four.fact_sentences
    assert_equal [ "5% of your time was low.", "The usual goal is under 4%." ], five.fact_sentences
    assert_equal "2% of your time was under 3.0\u00a0mmol/L.", one.fact_sentences.first
  end

  test "in mg/dL the limit is 54" do
    tldr = card(current: { pct_target: 64.0, pct_low: 1.0, pct_vlow: 2.0, sd: 48.0, low_hours: [ 14 ] },
                previous: { pct_target: 64.0, pct_low: 2.0, sd: 48.0 }, units: Glucose::Units::MGDL)

    assert_equal "2% of your time was under 54\u00a0mg/dL.", tldr.fact_sentences.first
  end

  test "the safety line speaks in all three word states" do
    better = card(current: { pct_target: 70.0, pct_low: 6.0, sd: 48.0 }, previous: { pct_target: 60.0, pct_low: 9.0, sd: 48.0 })
    worse = card(current: { pct_target: 60.0, pct_low: 6.0, sd: 48.0 }, previous: { pct_target: 70.0, pct_low: 5.0, sd: 48.0 })

    assert_equal [ :improvement, :change ], [ better.state, worse.state ]
    [ better, worse ].each { assert_equal "6% of your time was low. The usual goal is under 4%.", it.facts }
  end

  test "the grey state says the reason, not the safety line, and the numbers still show the low share" do
    tldr = card(current: { pct_target: 60.0, pct_low: 9.0, sd: 48.0 })

    assert_equal :cant_compare, tldr.state
    assert_equal [ "There's nothing from the 2 weeks before to compare with." ], tldr.fact_sentences
    assert_equal "9%", part(tldr, :low).value
  end

  test "the safety line replaces the lows sentence, even when the overnight row is shown" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 9.0, sd: 48.0, low_hours: [ 3 ] * 14)
    context = context_for(window, rows, rows_for(window.previous.to_a, pct_target: 64.0, pct_low: 9.0, sd: 48.0))

    shown = Insights::Tldr.new(context, shown_rules: %w[overnight_lows])

    assert_equal "9% of your time was low. The usual goal is under 4%.", shown.facts
  end

  # ---- the notes line: what else was going on ---------------------------

  def add_trip(from, to, city: "London", month: 8)
    ZonePeriod.create!(kind: "trip", zone: "Europe/London", city: city,
                       starts_at: Time.utc(2026, month, from, 8), ends_at: Time.utc(2026, month, to, 20))
  end

  def add_change(day, name: "Basal rates", month: 8, kind: "change", key: "basal/rates")
    sheet = Therapy::Sheet.find_by(aid_app: "trio") || Therapy::Sheet.create!(aid_app: "trio", started_on: Date.new(2026, 5, 1))
    sheet.entries.create!(kind: kind, setting_key: key, setting_name: name, changed_on: Date.new(2026, month, day))
  end

  # The notes line of a card that compares, built after the trips and changes
  # were written (the line is read when asked for).
  def notes_of(days: 14)
    card(current: { pct_target: 66.0, sd: 45.0 }, previous: { pct_target: 65.0, sd: 54.0 }, days: days)
    Insights::Tldr.new(@context).notes
  end

  test "no trips and no changes: no notes" do
    tldr = card(current: { pct_target: 66.0, sd: 45.0 }, previous: { pct_target: 65.0, sd: 54.0 })

    assert_nil tldr.notes
  end

  test "a trip or a change, with short names, says the names and the dates" do
    add_trip(10, 14)
    assert_equal "This period includes a trip to London (10–14 Aug).", notes_of

    ZonePeriod.delete_all
    add_change(18)
    assert_equal "This period includes a change to Basal rates on 18 Aug.", notes_of
  end

  # Both together are over what two lines of the narrowest card hold, even
  # with short names, so they say their dates instead.
  test "a trip and a change together say their dates, not their names" do
    add_trip(10, 14)
    add_change(18)

    assert_equal "This period includes a trip (10–14 Aug) and a Therapy change (18 Aug).", notes_of

    full = Insights::PeriodNotes.new(@context.window, zones: @context.zones).clauses.to_sentence
    assert_operator "This period includes #{full}.".length, :>, Insights::Thresholds::NOTES_MAX_CHARS
  end

  test "the sentence is full up to 76 characters and the dates form past it" do
    at_76 = "Abcdefghijklmnopqrstuvwxyzabcdef"
    add_trip(10, 14, city: at_76)

    full = notes_of
    assert_equal "This period includes a trip to #{at_76} (10–14 Aug).", full
    assert_equal 76, full.length

    ZonePeriod.delete_all
    add_trip(10, 14, city: "#{at_76}g")

    assert_equal "This period includes a trip (10–14 Aug).", notes_of
  end

  test "a long setting name alone drops its name and keeps its date" do
    add_change(18, name: "Overnight insulin sensitivity for the night shift")

    assert_equal "This period includes a Therapy change (18 Aug).", notes_of
  end

  test "the longest names a trip and a change can have say only their dates" do
    add_trip(10, 14, city: "Ho Chi Minh City")
    add_change(18, name: "Overnight insulin sensitivity")

    assert_equal "This period includes a trip (10–14 Aug) and a Therapy change (18 Aug).", notes_of
  end

  test "an app switch is a Therapy change once the names are dropped" do
    add_trip(10, 14)
    add_change(12, kind: "app_switched", key: nil, name: "Switched from Trio to Loop")

    assert_equal "This period includes a trip (10–14 Aug) and a Therapy change (12 Aug).", notes_of
  end

  test "trips and changes that spread over a quarter say only how many" do
    [ [ 5, 8, 6 ], [ 3, 6, 7 ], [ 1, 4, 8 ] ].each { |from, to, month| add_trip(from, to, month: month) }
    [ [ 10, 6 ], [ 20, 7 ], [ 2, 8 ], [ 18, 8 ] ].each { |day, month| add_change(day, month: month) }

    dates_form = "This period includes three trips (5 Jun – 4 Aug) and four Therapy changes (10 Jun – 18 Aug)."
    assert_operator dates_form.length, :>, Insights::Thresholds::NOTES_MAX_CHARS

    assert_equal "This period includes three trips and four Therapy changes.", notes_of(days: 90)
  end

  test "one trip and nothing else, two trips, and nothing at all" do
    add_trip(10, 14)
    assert_equal "This period includes a trip to London (10–14 Aug).", notes_of

    add_trip(16, 19, city: "Rome")
    assert_equal "This period includes two trips (10–19 Aug).", notes_of

    ZonePeriod.delete_all
    assert_nil notes_of
  end

  test "there are no notes in the grey state, however much there is in the period" do
    add_trip(10, 14)
    add_change(18)
    tldr = card(current: { pct_target: 68.0, sd: 51.0 })

    assert_equal :cant_compare, tldr.state
    assert_nil tldr.notes
  end

  test "the notes line comes before the lows line, and is absent when there is nothing to say" do
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0, low_hours: [ 3 ] * 14)
    context = context_for(window, rows, steady_before(window))
    quiet = ApplicationController.render(partial: "patterns/tldr", locals: { tldr: Insights::Tldr.new(context) })
    add_change(12)
    said = ApplicationController.render(partial: "patterns/tldr", locals: { tldr: Insights::Tldr.new(context) })

    assert_not_includes quiet, "tldr__notes"
    assert_includes said, "This period includes a change to Basal rates on 12 Aug."
    assert_operator said.index("tldr__headline"), :<, said.index("tldr__notes")
    assert_operator said.index("tldr__notes"), :<, said.index("tldr__facts")
  end

  test "a trip's city is the person's own text and is escaped on the page" do
    ZonePeriod.create!(kind: "trip", zone: "Europe/London", city: "<b>Rome</b>",
                       starts_at: Time.utc(2026, 8, 10, 8), ends_at: Time.utc(2026, 8, 14, 20))
    window = Window.new(end_date: TODAY, days: 14, today: TODAY)
    rows = rows_for(window.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)

    html = ApplicationController.render(partial: "patterns/tldr",
                                        locals: { tldr: Insights::Tldr.new(context_for(window, rows, steady_before(window))) })

    assert_includes html, "&lt;b&gt;Rome&lt;/b&gt;"
    assert_not_includes html, "<b>Rome</b>"
  end

  test "a day whose vector was never computed is not a low day" do
    tldr = card(current: { pct_target: 64.0, pct_low: 3.0, sd: 48.0, low_hours: [ 3, 3, 3 ] },
                previous: { pct_target: 63.0, pct_low: 3.0, sd: 48.0 })
    @context.day_stats.each { it.update_column(:hourly, nil) }

    assert_equal :stable, tldr.state
    assert_equal "Nothing under 3.9 mmol/L.", tldr.facts
  end

  # ---- every sentence the card can say is in en.yml ---------------------

  test "every key the card can produce exists" do
    Insights::Tldr::LEAD_KEYS.each do |key|
      assert I18n.exists?("patterns.tldr.lead.#{key}"), "lead.#{key}"
    end
    Insights::Tldr::REASONS.each do |key|
      assert I18n.exists?("patterns.tldr.cant_compare.#{key}"), "cant_compare.#{key}"
    end
    %w[one other].each { assert I18n.exists?("patterns.tldr.cant_compare.few_days.#{it}"), "few_days.#{it}" }
    %w[one other].each { assert I18n.exists?("patterns.tldr.cant_compare.few_days_before.has.#{it}"), "few_days_before.has.#{it}" }
    assert I18n.exists?("patterns.tldr.cant_compare.few_days_before.needs")
    %w[headline].each { assert I18n.exists?("patterns.tldr.cant_compare.#{it}") }
    %w[none one both all some spread].each { assert I18n.exists?("patterns.tldr.facts.#{it}"), "facts.#{it}" }
    %w[low vlow goal].each { assert I18n.exists?("patterns.tldr.safety.#{it}"), "safety.#{it}" }
    %w[tir high low].each { assert I18n.exists?("patterns.tldr.parts.#{it}"), "parts.#{it}" }
    %w[up_good up_warn down_good down_warn].each { assert I18n.exists?("patterns.tldr.change.#{it}"), "change.#{it}" }
    assert I18n.exists?("patterns.tldr.day_bar")
    %w[trip therapy].each do |kind|
      %w[one other].each { assert I18n.exists?("patterns.tldr.notes.#{kind}.#{it}"), "notes.#{kind}.#{it}" }
    end
    %w[includes switched switched_plain].each { assert I18n.exists?("patterns.tldr.notes.#{it}"), "notes.#{it}" }
    %w[trip_dates trip_count therapy_dates therapy_count].each do |kind|
      %w[one other].each { assert I18n.exists?("patterns.tldr.notes.#{kind}.#{it}"), "notes.#{kind}.#{it}" }
    end
  end

  test "the headline never leaves a placeholder or a hole" do
    cards = [
      card(current: { pct_target: 68.0, sd: 51.0 }, previous: { pct_target: 60.0, sd: 51.0 }),
      card(current: { pct_target: 55.0, sd: 51.0 }, previous: { pct_target: 65.0, sd: 51.0 }),
      card(current: { pct_target: 64.0, sd: 51.0 }, previous: { pct_target: 64.0, sd: 51.0 }),
      card(current: { pct_target: 64.0, sd: 51.0 })
    ]

    cards.each do |tldr|
      assert_no_match(/%\{|translation missing/, "#{tldr.headline} #{tldr.facts}")
      assert tldr.headline.end_with?("."), tldr.headline
    end
  end

  # ---- the parts -------------------------------------------------------

  test "the parts come out in range, high, low, named the way a person says them" do
    tldr = card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 })

    assert_equal %i[tir high low], tldr.parts.map(&:key)
    assert_equal [ "in range", "high", "low" ], tldr.parts.map(&:label)
    assert_equal [ Glucose::Buckets.fill(:target), Glucose::Buckets.fill(:high), Glucose::Buckets.fill(:low) ],
                 tldr.parts.map(&:fill), "the diary's own colours"
  end

  test "a share above nothing and under half a point reads under one, never zero" do
    tldr = card(current: { pct_target: 99.7, pct_low: 0.3, sd: 48.0 },
                previous: { pct_target: 99.7, pct_low: 0.3, sd: 48.0 })

    assert_equal "<1%", part(tldr, :low).value
    assert_equal "0%", part(tldr, :high).value, "a share that is nothing at all is still zero"
    assert_equal "100%", part(tldr, :tir).value
  end

  test "in range down with high up is two moves the other way" do
    tldr = card(current: { pct_target: 60.0, pct_low: 2.0, sd: 51.0 },
                previous: { pct_target: 68.0, pct_low: 2.0, sd: 51.0 })

    assert_equal [ -8, 8, nil ], tldr.parts.map(&:delta)
    assert_equal [ :warn, :warn, nil ], tldr.parts.map(&:tone)
    assert_equal "down 8, not as good as before", part(tldr, :tir).change_label
    assert_equal "up 8, not as good as before", part(tldr, :high).change_label
  end

  test "in range up with high down is two moves the good way" do
    tldr = card(current: { pct_target: 68.0, pct_low: 2.0, sd: 51.0 },
                previous: { pct_target: 60.0, pct_low: 2.0, sd: 51.0 })

    assert_equal [ 8, -8, nil ], tldr.parts.map(&:delta)
    assert_equal [ :good, :good, nil ], tldr.parts.map(&:tone)
    assert_equal "up 8, better than before", part(tldr, :tir).change_label
    assert_equal "down 8, better than before", part(tldr, :high).change_label
  end

  test "a move under one point is nothing to draw" do
    tldr = card(current: { pct_target: 64.4, pct_low: 2.0, sd: 48.0 },
                previous: { pct_target: 64.0, pct_low: 2.0, sd: 48.0 })

    assert_nil part(tldr, :tir).delta
    assert_nil part(tldr, :tir).tone
    assert_nil part(tldr, :tir).change_label
  end

  test "the day bar is low, in range, high, and always the whole day" do
    tldr = card(current: { pct_target: 84.0, pct_low: 0.0, sd: 48.0 },
                previous: { pct_target: 80.0, pct_low: 0.0, sd: 48.0 })

    assert_equal [ 0.0, 84.0, 16.0 ], tldr.day_bar.map { it.first.round(6) }
    assert_equal [ Glucose::Buckets.fill(:low), Glucose::Buckets.fill(:target), Glucose::Buckets.fill(:high) ],
                 tldr.day_bar.map(&:last)
    assert_equal "An average day: 84% in range, 16% high, 0% low", tldr.day_bar_label
  end

  test "the grey state draws its numbers and its bar in grey" do
    tldr = card(current: { pct_target: 68.0, sd: 51.0 })

    assert_equal :cant_compare, tldr.state
    assert_equal [ "var(--ink-300)" ], tldr.parts.map(&:fill).uniq
    assert_equal [ "var(--ink-300)" ], tldr.day_bar.map(&:last).uniq
  end

  # ---- the rail says the same thing (SPEC §8.4.1) -----------------------

  test "the card's time in range and the rail's time-in-range chip agree" do
    [ [ 68.0, 60.0 ], [ 55.0, 65.0 ], [ 64.0, 61.0 ], [ 70.0, 64.0 ] ].each do |now, before|
      DayStat.delete_all
      tldr = card(current: { pct_target: now, sd: 48.0 }, previous: { pct_target: before, sd: 48.0 })
      chip = Rail::Chip.for(:tir, aggregate: @context.aggregate, previous: @context.previous_aggregate,
                            units: Glucose::Units::MMOL)

      next if chip.unchanged?   # the chip's own epsilon is two points, the card's is one
      assert_equal chip.text.delete("+−"), part(tldr, :tir).delta.abs.to_s,
                   "#{now} against #{before}"
    end
  end

  # ---- the seal's label ------------------------------------------------

  test "the seal is labelled by its word, or neutrally when there is none" do
    with_word = card(current: { pct_target: 64.0, sd: 48.0 }, previous: { pct_target: 63.0, sd: 48.0 })
    without = card(current: { pct_target: 64.0, sd: 48.0 })

    assert_equal "Stable", with_word.aria_label
    assert_equal "How this period compares", without.aria_label
  end

  # ---- a green seal for a steady period at goal ----------------------------

  def seal_disc(tldr)
    html = ApplicationController.render(partial: "patterns/tldr", locals: { tldr: tldr })
    doc = Nokogiri::HTML.fragment(html)
    [ doc.at_css(".tldr")["class"].split, doc.at_css(".tldr__seal-svg g circle")["fill"] ]
  end

  test "steady, in range 70% or more and no lows warning: the seal is green, the word is still Stable" do
    tldr = steady(low_hours: [], pct_target: 72.0, pct_low: 1.0)

    assert_equal :stable, tldr.state
    assert_predicate tldr, :goal?
    assert_equal "Stable", tldr.pill
    assert_equal "var(--green-500)", tldr.seal_fill
    assert_equal "Stable, and at the usual goals", tldr.aria_label
    classes, fill = seal_disc(tldr)
    assert_includes classes, "tldr--goal"
    assert_includes classes, "tldr--stable"
    assert_equal "var(--green-500)", fill
  end

  test "seventy is at goal and just under it is not" do
    assert_predicate steady(low_hours: [], pct_target: 70.0, pct_low: 1.0), :goal?
    assert_not_predicate steady(low_hours: [], pct_target: 69.9, pct_low: 1.0), :goal?
  end

  test "steady and not in range enough stays grey" do
    tldr = steady(low_hours: [], pct_target: 60.0, pct_low: 1.0)

    assert_equal :stable, tldr.state
    assert_not_predicate tldr, :goal?
    assert_equal "var(--ink-400)", tldr.seal_fill
    assert_equal "Stable", tldr.aria_label
    classes, fill = seal_disc(tldr)
    assert_not_includes classes, "tldr--goal"
    assert_equal "var(--ink-400)", fill
  end

  test "steady and in range, with too much time low or very low, is not green and has the safety line" do
    low = steady(low_hours: [], pct_target: 75.0, pct_low: 5.0)
    very_low = steady(low_hours: [], pct_target: 75.0, pct_low: 0.0, pct_vlow: 2.0)

    [ low, very_low ].each do |tldr|
      assert_equal :stable, tldr.state
      assert_not_predicate tldr, :goal?
      assert_equal "var(--ink-400)", tldr.seal_fill
      assert_equal 2, tldr.fact_sentences.length, "the safety line is what stops the green"
    end
  end

  test "improvement is green already, change is amber, and neither is the goal state" do
    improvement = card(current: { pct_target: 75.0, pct_low: 1.0, sd: 48.0 }, previous: { pct_target: 65.0, pct_low: 1.0, sd: 48.0 })
    slip = card(current: { pct_target: 81.0, pct_low: 1.0, sd: 48.0 }, previous: { pct_target: 85.0, pct_low: 1.0, sd: 48.0 })

    assert_equal [ :improvement, :change ], [ improvement.state, slip.state ]
    [ improvement, slip ].each { assert_not_predicate it, :goal? }
    assert_equal "Improvement", improvement.aria_label
    assert_equal "var(--green-500)", improvement.seal_fill
    assert_equal "var(--status-amber)", slip.seal_fill, "85 down to 81 is still a change, in amber, by design"
    assert_not_includes seal_disc(improvement).first, "tldr--goal"
    assert_not_includes seal_disc(slip).first, "tldr--goal"
  end

  test "the grey state is never green, however well the period went" do
    tldr = card(current: { pct_target: 85.0, pct_low: 1.0, sd: 48.0 })

    assert_equal :cant_compare, tldr.state
    assert_not_predicate tldr, :goal?
    assert_equal "var(--ink-400)", tldr.seal_fill
    assert_equal "How this period compares", tldr.aria_label
    assert_not_includes seal_disc(tldr).first, "tldr--goal"
  end
end
