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
  def card(current:, previous: nil, days: 14, current_days: nil, previous_days: nil, skip_current: [])
    DayStat.delete_all   # a test that builds two cards reuses the same dates
    Current.history = nil   # and the first day with readings moves with them
    window = Window.new(end_date: TODAY, days: days, today: TODAY)
    now = rows_for((window.to_a - skip_current).last(current_days || days), **current)
    before = previous ? rows_for(window.previous.to_a.last(previous_days || days), **previous) : []

    Insights::Tldr.new(context_for(window, now, before, days: days))
  end

  # A period before that is as full as the one it is compared with and says
  # nothing new, for tests about the grey line that need a card that compares.
  def steady_before(window) = rows_for(window.previous.to_a, pct_target: 64.0, pct_low: 2.0, sd: 48.0)

  def context_for(window, now, before, days: 14)
    @context = Insights::Context.new(
      window: window, dates: window.to_a, stats: now, low: LOW, high: HIGH,
      units: Glucose::Units::MMOL, zones: "UTC", readings: [],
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
    assert_equal "All three lows between midnight and six.", tldr.facts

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
    assert_equal "More time low than the 2 weeks before, about 60 minutes a day more below range.",
                 tldr.headline
    assert_equal "Four of your six lows were between midnight and six.", tldr.facts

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
    assert_equal "One of your four lows was between midnight and six.", tldr.facts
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

    assert_equal "Fewer lows than the 2 weeks before, about 60 minutes a day less below range.",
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

  test "a thin period before is not something to compare with" do
    sensor = card(current: { pct_target: 64.0, sd: 48.0 },
                  previous: { pct_target: 63.0, sd: 48.0, sensor: 50.0 })
    days = card(current: { pct_target: 64.0, sd: 48.0 },
                previous: { pct_target: 63.0, sd: 48.0 }, previous_days: 5)
    one_day = card(current: { pct_target: 64.0, sd: 48.0 },
                   previous: { pct_target: 63.0, sd: 48.0 }, previous_days: 1)

    [ sensor, days, one_day ].each do |tldr|
      assert_equal :sensor_before, tldr.reason
      assert_equal "Your sensor was off a lot in the 2 weeks before.", tldr.facts
    end
  end

  test "the checks run in order: this period's days, this period's sensor, anything before, the sensor before" do
    all_bad = { current: { pct_target: 64.0, sd: 48.0, sensor: 40.0 },
                previous: { pct_target: 63.0, sd: 48.0, sensor: 40.0 } }

    assert_equal :few_days, card(**all_bad, current_days: 3).reason
    assert_equal :sensor_this, card(**all_bad).reason
    assert_equal :nothing_before, card(current: { pct_target: 64.0, sd: 48.0 }).reason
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

    assert_equal "The one low was between midnight and six.",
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

    assert_includes Insights::Tldr.new(context).facts, "between midnight and six"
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

    assert_includes facts, "between five and midnight"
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

  # ---- the notes line: what else was going on ---------------------------

  def add_trip(from, to)
    ZonePeriod.create!(kind: "trip", zone: "Europe/London", city: "London",
                       starts_at: Time.utc(2026, 8, from, 8), ends_at: Time.utc(2026, 8, to, 20))
  end

  def add_change(day, name: "Basal rates")
    sheet = Therapy::Sheet.find_by(aid_app: "trio") || Therapy::Sheet.create!(aid_app: "trio", started_on: Date.new(2026, 8, 1))
    sheet.entries.create!(kind: "change", setting_key: "basal/rates", setting_name: name, changed_on: Date.new(2026, 8, day))
  end

  test "no trips and no changes: no notes" do
    tldr = card(current: { pct_target: 66.0, sd: 45.0 }, previous: { pct_target: 65.0, sd: 54.0 })

    assert_nil tldr.notes
  end

  test "a trip, a change, or both say what the period includes" do
    card(current: { pct_target: 66.0, sd: 45.0 }, previous: { pct_target: 65.0, sd: 54.0 })
    add_trip(10, 14)
    only_trip = Insights::Tldr.new(@context).notes
    add_change(18)
    both = Insights::Tldr.new(@context).notes

    assert_equal "This period includes a trip to London (10–14 Aug).", only_trip
    assert_equal "This period includes a trip to London (10–14 Aug) and a change to Basal rates on 18 Aug.", both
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
    tldr = card(current: { pct_target: 64.0, pct_low: 8.0, sd: 48.0, low_hours: [ 3, 3, 3 ] },
                previous: { pct_target: 63.0, pct_low: 8.0, sd: 48.0 })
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
    %w[headline].each { assert I18n.exists?("patterns.tldr.cant_compare.#{it}") }
    %w[none one all some_one some].each { assert I18n.exists?("patterns.tldr.facts.#{it}"), "facts.#{it}" }
    %w[tir high low].each { assert I18n.exists?("patterns.tldr.parts.#{it}"), "parts.#{it}" }
    %w[up_good up_warn down_good down_warn].each { assert I18n.exists?("patterns.tldr.change.#{it}"), "change.#{it}" }
    assert I18n.exists?("patterns.tldr.day_bar")
    %w[trip therapy].each do |kind|
      %w[one other].each { assert I18n.exists?("patterns.tldr.notes.#{kind}.#{it}"), "notes.#{kind}.#{it}" }
    end
    %w[includes switched switched_plain].each { assert I18n.exists?("patterns.tldr.notes.#{it}"), "notes.#{it}" }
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
end
