require "test_helper"

# Every rule in SPEC §9, with a case that fires it and a near miss that must
# not. The fixtures are hand-built so the numbers in the copy are checkable.
class Insights::RulesTest < ActiveSupport::TestCase
  LOW = 70.0
  HIGH = 180.0
  TODAY = Date.new(2026, 8, 21) # a Friday

  setup do
    @user = create_user(timezone: "UTC", low_mgdl: LOW, high_mgdl: HIGH)
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  # ---- fixture helpers ---------------------------------------------------

  # `shape` is a hash of minute => value, applied to each day given.
  def seed(days, shape, treatments: {})
    days.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import(shape.map { |minute, value|
        { measured_at: midnight + minute.minutes, value_mgdl: value,
          source_uid: "r-#{date}-#{minute}", day: date }
      })
      Array(treatments[date]).each_with_index do |dose, index|
        Treatment.import([ { occurred_at: midnight + dose[:minute].minutes, day: date,
                             kind: dose[:kind] || "bolus", insulin: dose[:units],
                             carbs: dose[:carbs], label: dose[:label],
                             rate: dose[:rate], duration_min: dose[:duration_min],
                             target_low: dose[:target_low], percentage: dose[:percentage],
                             automatic: dose[:automatic] || false,
                             source_uid: "b-#{date}-#{index}" } ])
      end
      DayStat.recompute(date, user: @user)
    end
  end

  # What the loop uploaded (SPEC §5.8): `samples` is a hash of minute => iob.
  def seed_on_board(days, samples)
    days.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      OnBoardSample.import(samples.map { |minute, iob|
        { sampled_at: midnight + minute.minutes, day: date, iob: iob,
          device: "Trio", source_uid: "ob-#{date}-#{minute}" }
      })
    end
  end

  # A low that lasts: three readings, a quarter of an hour, deepest first.
  def low_at(*minutes, value: 55)
    minutes.flat_map { |minute| [ minute, minute + 5, minute + 10 ] }.to_h { [ it, value ] }
  end

  def flat(value, every: 30)
    (0...1440).step(every).to_h { [ it, value ] }
  end

  def window_of(length, ending: TODAY)
    Window.new(end_date: ending, days: length, today: TODAY)
  end

  def context_for(length: 14, ending: TODAY)
    window = window_of(length, ending: ending)
    Insights::Context.new(
      window: window, dates: window.to_a,
      stats: DayStat.between(window.start_date, window.end_date).to_a,
      low: LOW, high: HIGH, units: "mmol", zones: "UTC"
    )
  end

  def rule(klass, **options) = klass.new(context_for(**options)).call

  def days_back(count, from: TODAY) = (0...count).map { from - it }

  # ---- 1. time of day highs ---------------------------------------------

  # The rewrite (SPEC §9): the title counts the days behind it, and the body
  # compares when the window's meals were dosed on those days against the rest.
  HIGH_AFTERNOON = (11 * 60...17 * 60).step(30).to_h { [ it, 260 ] }

  # Lunch at half past twelve; the bolus lands `dosed` minutes after it, so a
  # negative number is a pre-bolus.
  def lunch_at(dosed)
    [ { minute: 12 * 60 + 30, kind: "carbs", carbs: 50.0 },
      { minute: 12 * 60 + 30 + dosed, units: 5.0 } ]
  end

  test "an ignored part of the day gives the next one its turn" do
    seed(days_back(14), flat(120).merge((6 * 60...17 * 60).step(30).to_h { [ it, 260 ] }))
    first = rule(Insights::Rules::TimeOfDayHighs)
    second = Insights::Rules::TimeOfDayHighs.new(context_for, skip: [ first.subject ]).call
    third = Insights::Rules::TimeOfDayHighs.new(context_for, skip: [ first.subject, second.subject ]).call

    assert_equal %w[afternoon morning], [ first.subject, second.subject ].sort
    assert_nil third
  end

  test "a part of the day that runs high counts its days, and says when the meals went in" do
    high = days_back(8)
    calm = days_back(14) - high
    seed(high, flat(120).merge(HIGH_AFTERNOON), treatments: high.to_h { [ it, lunch_at(5) ] })
    seed(calm, flat(120), treatments: calm.to_h { [ it, lunch_at(-15) ] })

    found = rule(Insights::Rules::TimeOfDayHighs)

    assert found
    assert_equal "Eight of 14 afternoons ran above range, 11 am to 5 pm.", found.title
    assert_equal "On the afternoons that ran above range, meals were bolused 5 minutes after the carbs " \
                 "you logged; on the six that stayed in range, 15 minutes before the carbs you logged.",
                 found.body
    assert_match(/What would you change\?/, found.ask)
    assert_equal "afternoon", found.subject
    assert_equal "afternoons", found.window
    assert_equal "Six afternoons in this period stayed in range.",
                 found.evidence.counterweight
  end

  test "meals dosed the same way on both sides leave the denominator" do
    high = days_back(8)
    calm = days_back(14) - high
    seed(high, flat(120).merge(HIGH_AFTERNOON), treatments: high.to_h { [ it, lunch_at(-12) ] })
    seed(calm, flat(120), treatments: calm.to_h { [ it, lunch_at(-15) ] })

    found = rule(Insights::Rules::TimeOfDayHighs)

    assert_equal "Six afternoons in this period stayed in range.", found.body
    assert_equal found.body, found.evidence.counterweight
  end

  test "too few meals to compare leaves the denominator" do
    high = days_back(8)
    calm = days_back(14) - high
    seed(high, flat(120).merge(HIGH_AFTERNOON), treatments: high.to_h { [ it, lunch_at(5) ] })
    # Two lunches on the calm side, one short of the lever's three.
    seed(calm, flat(120), treatments: calm.first(2).to_h { [ it, lunch_at(-15) ] })

    assert_equal "Six afternoons in this period stayed in range.",
                 rule(Insights::Rules::TimeOfDayHighs).body
  end

  test "with no meals to compare the highs body asks what the loop had on its way" do
    high = days_back(8)
    calm = days_back(14) - high
    seed(high, flat(120).merge(HIGH_AFTERNOON))
    seed(calm, flat(120))
    # The afternoon's peak is its first reading at eleven; the loop was still
    # carrying insulin then.
    seed_on_board(high, { 11 * 60 => 1.6 })
    seed_on_board(calm, { 11 * 60 => 0.4 })

    assert_equal "At the peak the loop still had 1.6 U or more of insulin on its way on " \
                 "eight of those afternoons, against about 0.4 U usually.",
                 rule(Insights::Rules::TimeOfDayHighs).body
  end

  # Nearly every afternoon peak has a unit on board, good days included.
  test "insulin on its way that is there on ordinary days too is not worth saying" do
    high = days_back(8)
    calm = days_back(14) - high
    seed(high, flat(120).merge(HIGH_AFTERNOON))
    seed(calm, flat(120))
    seed_on_board(high, { 11 * 60 => 3.0 })
    seed_on_board(calm, { 11 * 60 => 2.8 })

    assert_equal "Six afternoons in this period stayed in range.",
                 rule(Insights::Rules::TimeOfDayHighs).body
  end

  test "with no other days to compare against, nothing is said about the insulin" do
    seed(days_back(14), flat(120).merge(HIGH_AFTERNOON))
    seed_on_board(days_back(14), { 11 * 60 => 3.0 })

    assert_equal "Zero afternoons in this period stayed in range.",
                 rule(Insights::Rules::TimeOfDayHighs).body
  end

  test "a window above range on no day of its own has nothing to open" do
    # Fifteen of each afternoon's 72 readings above range: 21% pooled, over the
    # trigger, and 20.8% on every single day, under the share a row needs.
    thin = (11 * 60...(11 * 60 + 75)).step(5).to_h { [ it, 260 ] }
    seed(days_back(14), flat(120, every: 5).merge(thin))

    assert_nil rule(Insights::Rules::TimeOfDayHighs)
  end

  test "a day that is high for less than a fifth of a part says nothing" do
    shape = flat(120).merge({ 11 * 60 => 260 })
    seed(days_back(14), shape)

    assert_nil rule(Insights::Rules::TimeOfDayHighs)
  end

  # ---- 2 and 3. lows ----------------------------------------------------

  # The rewrite (SPEC §9): the title names the moment and the hours, and the
  # body says what came before the lows.
  test "lows name the nights they happened on and the hours they happened between" do
    Current.user.update!(count_carbs: true)
    seed(days_back(14), flat(120, every: 5))
    # Not consecutive, so the evening before each low is a day of its own.
    lows = [ TODAY - 1, TODAY - 3, TODAY - 5 ]
    seed(lows, flat(120, every: 5).merge(low_at(90)))
    # A correction at half past eleven the night before, two hours before the
    # low: the look-back crosses midnight and has to find it there.
    doses = lows.to_h { [ it - 1, [ { minute: 1410, units: 1.2 } ] ] }
    seed(doses.keys, flat(120, every: 5), treatments: doses)

    found = rule(Insights::Rules::LowDays)

    assert found
    assert_equal "Three nights this fortnight you went under 3.9 between 1 and 2 am.", found.title
    assert_equal "Three of them followed a correction bolus after 11 pm.", found.body
    assert_equal 63, found.rank
    assert_equal :lows, found.group
    assert_equal "nights", found.window
    assert_equal "Eleven nights had nothing under 3.9 mmol/L.", found.evidence.counterweight
  end

  test "with nothing before them the body is the counterweight" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ], flat(120, every: 5).merge(low_at(180)))

    found = rule(Insights::Rules::LowDays)

    assert_equal "Eleven nights had nothing under 3.9 mmol/L.", found.body
    assert_equal found.body, found.evidence.counterweight
  end

  test "a meal bolus before the lows is named as one" do
    Current.user.update!(count_carbs: true)
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    doses = lows.to_h { [ it, [ { minute: 60, units: 6.0, carbs: 50.0 } ] ] }
    seed(lows, flat(120, every: 5).merge(low_at(180)), treatments: doses)

    assert_equal "Three of them followed a meal bolus after 1 am.",
                 rule(Insights::Rules::LowDays).body
  end

  test "lows spread through the day lose the hours from the title" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1 ], flat(120, every: 5).merge(low_at(180)))
    seed([ TODAY - 2 ], flat(120, every: 5).merge(low_at(500)))
    seed([ TODAY - 3 ], flat(120, every: 5).merge(low_at(900)))

    assert_equal "Three days this fortnight you went under 3.9.",
                 rule(Insights::Rules::LowDays).title
  end

  # "One of your two low days was between 11 and 12" read as a pattern and was
  # as true of the other low day, which the rows underneath showed at 23:14. A
  # part is named only when more than half of the low days are in it, so one in
  # two (and a 2-2 split, where the earlier part used to win the tie) names none.
  test "two low days in two parts name no hours, in the title, the question or the experiment" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1 ], flat(120, every: 5).merge(low_at(11 * 60 + 45)))
    seed([ TODAY - 2 ], flat(120, every: 5).merge(low_at(23 * 60 + 15)))

    found = rule(Insights::Rules::LowDays)

    assert_equal "Two days this fortnight you went under 3.9.", found.title
    assert_equal "I had lows on two days in the last 2 weeks, at different times of day. " \
                 "What is causing them?", found.ask
    assert_equal "all", found.window, "no part to pre-select, so the experiment watches the whole day"
    assert_equal 2, found.evidence.rows.length, "the rows are still every low day"
  end

  test "a tie between two parts names neither" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1, TODAY - 2 ], flat(120, every: 5).merge(low_at(180)))
    seed([ TODAY - 3, TODAY - 4 ], flat(120, every: 5).merge(low_at(20 * 60)))

    found = rule(Insights::Rules::LowDays)

    assert_equal "Four days this fortnight you went under 3.9.", found.title
    assert_equal "I had lows on four days in the last 2 weeks, at different times of day. " \
                 "What is causing them?", found.ask
    assert_equal "Ten days had nothing under 3.9 mmol/L.", found.evidence.counterweight,
                 "and the days are days, not the nights the tie-break would have said"
  end

  test "more than half of the low days in one part is enough to name it" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1, TODAY - 2 ], flat(120, every: 5).merge(low_at(180)))
    seed([ TODAY - 3 ], flat(120, every: 5).merge(low_at(900)))

    found = rule(Insights::Rules::LowDays)

    assert_equal "Two of your three low days this fortnight were between 3 and 4 am.", found.title
    assert_equal "nights", found.window
  end

  # The title used to write every low day beside the hours of the part most of
  # them fell in: "five days you went under 3.9 between 7 and 8 pm" when three
  # were. It says the tally's count, of all of them, and the rows stay every
  # low day (SPEC §9).
  test "lows in two parts say how many of the low days were in the part, not all of them" do
    seed(days_back(14), flat(120, every: 5))
    evening = flat(120, every: 5).merge(low_at(19 * 60))
    # One evening low of three readings and a deeper, single reading at night:
    # the day is filed under the evening (more readings) and its row shows the
    # night (the deepest).
    mixed = flat(120, every: 5).merge({ 3 * 60 => 45, 19 * 60 => 55, 19 * 60 + 5 => 55,
                                        19 * 60 + 10 => 55 })
    night = flat(120, every: 5).merge(low_at(3 * 60))
    seed([ TODAY - 1, TODAY - 2 ], evening)
    seed([ TODAY - 3 ], mixed)
    seed([ TODAY - 4, TODAY - 5 ], night)

    found = rule(Insights::Rules::LowDays)

    assert_equal "Three of your five low days this fortnight were between 7 and 8 pm.", found.title
    assert_equal "I had lows on five days in the last 2 weeks, and on three of those days they " \
                 "came mostly in the evening. What is causing them?", found.ask
    assert_equal 5, found.evidence.rows.length, "the rows are every low day, as their lead says"
    assert_equal "Low at 3:00 am.", found.evidence.rows.find { it.day == TODAY - 3 }.note
  end

  test "every low day in one part keeps the count of low days" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ], flat(120, every: 5).merge(low_at(19 * 60)))

    found = rule(Insights::Rules::LowDays)

    assert_equal "Three days this fortnight you went under 3.9 between 7 and 8 pm.", found.title
    assert_equal "I had lows on three days in the last 2 weeks, most often in the evening. " \
                 "What is causing them?", found.ask
  end

  test "hours that straddle noon keep both meridiems" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1 ], flat(120, every: 5).merge(low_at(11 * 60 + 30)))
    seed([ TODAY - 2 ], flat(120, every: 5).merge(low_at(12 * 60 + 30)))

    assert_equal "Two days this fortnight you went under 3.9 between 11 am and 1 pm.",
                 rule(Insights::Rules::LowDays).title
  end

  # ---- 2b. the loop's own numbers as the second lever (SPEC §9) ---------

  test "with nothing logged the body says what the loop still had working" do
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(lows, flat(120, every: 5).merge(low_at(180)))
    seed_on_board(lows, { 175 => 2.4 })
    seed_on_board(days_back(14) - lows, { 180 => 0.6 })

    assert_equal "On three of them the loop still had 2.4 U or more of insulin working " \
                 "when the low began, against about 0.6 U usually.", rule(Insights::Rules::LowDays).body
  end

  test "a sample too far from the low cannot speak for it" do
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(lows, flat(120, every: 5).merge(low_at(180)))
    # Twenty minutes away: past the quarter of an hour a sample is allowed to
    # speak for.
    seed_on_board(lows, { 160 => 2.4 })

    assert_equal "Eleven nights had nothing under 3.9 mmol/L.",
                 rule(Insights::Rules::LowDays).body
  end

  test "a bolus by somebody who logs no carbs is a bolus, and nothing more is claimed" do
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    doses = lows.to_h { [ it, [ { minute: 60, units: 6.0 } ] ] }
    seed(lows, flat(120, every: 5).merge(low_at(180)), treatments: doses)

    assert_equal "Three of them followed a bolus after 1 am.", rule(Insights::Rules::LowDays).body

    Current.user.update!(count_carbs: true)
    assert_equal "Three of them followed a correction bolus after 1 am.", rule(Insights::Rules::LowDays).body
  end

  # The overnight rule used to carry this, behind a row that always outranked
  # it: a night asks first whether the loop had already given up.
  test "at night a basal the loop had already cut comes before the bolus" do
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(lows, flat(120, every: 5).merge(low_at(180)), treatments: lows.to_h {
      [ it, [ { minute: 60, units: 1.2 }, { kind: "temp_basal", minute: 65, rate: 0.0, duration_min: 90 } ] ]
    })

    found = rule(Insights::Rules::LowDays)

    assert_equal "On three of them the loop had already cut your basal for over an hour " \
                 "before the low.", found.body
    assert_equal "I went low on three nights in the last 2 weeks. " \
                 "What would you change about my overnight basal?", found.ask
    assert_equal "night", found.subject
  end

  test "by day the bolus still comes before the loop's own numbers" do
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(lows, flat(120, every: 5).merge(low_at(840)), treatments: lows.to_h {
      [ it, [ { minute: 720, units: 1.2 }, { kind: "temp_basal", minute: 725, rate: 0.0, duration_min: 90 } ] ]
    })

    found = rule(Insights::Rules::LowDays)

    assert_equal "Three of them followed a bolus after 12 pm.", found.body
    assert_equal "afternoon", found.subject
  end

  test "the body counts the lows in the title and no others" do
    seed(days_back(14), flat(120, every: 5))
    dose = [ { minute: 60, units: 1.2 }, { minute: 840, units: 1.2 } ]
    nights = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(nights, flat(120, every: 5).merge(low_at(180)), treatments: nights.to_h { [ it, dose ] })
    others = [ TODAY - 5, TODAY - 6 ]
    seed(others, flat(120, every: 5).merge(low_at(900)), treatments: others.to_h { [ it, dose ] })

    found = rule(Insights::Rules::LowDays)

    assert_equal "Three of your five low days this fortnight were between 3 and 4 am.", found.title
    assert_equal "Three of them followed a bolus after 1 am.", found.body
    assert_equal 5, found.evidence.rows.length, "the rows are still every low"
  end

  test "lows spread through the day are a subject of their own" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1 ], flat(120, every: 5).merge(low_at(180)))
    seed([ TODAY - 2 ], flat(120, every: 5).merge(low_at(900)))

    assert_equal "spread", rule(Insights::Rules::LowDays).subject
  end

  test "a loop that was holding delivery back is the second thing the low asks about" do
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    cut = [ { kind: "temp_basal", minute: 60, rate: 0.0, duration_min: 90 } ]
    seed(lows, flat(120, every: 5).merge(low_at(180)),
         treatments: lows.to_h { [ it, cut ] })
    # The loop was reporting, and reporting almost nothing on board.
    seed_on_board(lows, { 175 => 0.1 })

    assert_equal "On three of them the loop had already cut your basal for over an hour " \
                 "before the low.", rule(Insights::Rules::LowDays).body
  end

  test "a logged dose still wins over the loop's own numbers" do
    Current.user.update!(count_carbs: true)
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    doses = lows.to_h { [ it, [ { minute: 60, units: 1.2 } ] ] }
    seed(lows, flat(120, every: 5).merge(low_at(180)), treatments: doses)
    seed_on_board(lows, { 175 => 2.4 })

    assert_equal "Three of them followed a correction bolus after 1 am.",
                 rule(Insights::Rules::LowDays).body
  end

  test "two lows on one night are one night in the body, as they are in the title" do
    Current.user.update!(count_carbs: true)
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    # Two separate episodes a night — an hour apart, well past the half hour
    # that would join them — each with a dose in front of it.
    doses = lows.to_h { [ it, [ { minute: 60, units: 1.2 }, { minute: 240, units: 1.2 } ] ] }
    seed(lows, flat(120, every: 5).merge(low_at(180, 300)), treatments: doses)

    found = rule(Insights::Rules::LowDays)

    assert_equal "Three nights this fortnight you went under 3.9 between 3 and 6 am.", found.title
    assert_equal "Three of them followed a correction bolus after 1 am.", found.body,
                 "six episodes over three nights is three, not six"
  end

  test "two lows on one night are one night for the loop's numbers too" do
    seed(days_back(14), flat(120, every: 5))
    lows = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(lows, flat(120, every: 5).merge(low_at(180, 300)))
    seed_on_board(lows, { 175 => 2.4, 295 => 2.4 })
    seed_on_board(days_back(14) - lows, { 180 => 0.6, 300 => 0.6 })

    assert_equal "On three of them the loop still had 2.4 U or more of insulin working " \
                 "when the low began, against about 0.6 U usually.", rule(Insights::Rules::LowDays).body
  end

  test "a person with no loop gets the denominator, not a claim" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ], flat(120, every: 5).merge(low_at(180)))

    assert_equal "Eleven nights had nothing under 3.9 mmol/L.",
                 rule(Insights::Rules::LowDays).body
  end

  test "a low on a single day is not yet a pattern" do
    seed(days_back(14), flat(120))
    seed([ TODAY - 1 ], flat(120).merge(low_at(120)))

    assert_nil rule(Insights::Rules::LowDays)
  end

  # ---- 2c. a dip is not a low day (SPEC §9 rule 2) ----------------------

  test "one reading under the line is not a low day, and the row says it left it out" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ], flat(120, every: 5).merge(low_at(180)))
    seed([ TODAY - 5, TODAY - 6 ], flat(120, every: 5).merge({ 900 => 65 }))

    found = rule(Insights::Rules::LowDays)

    assert_equal "Three nights this fortnight you went under 3.9 between 3 and 4 am.", found.title
    assert_equal "Nine nights had nothing under 3.9 mmol/L. Lows shorter than 15 minutes are left out, " \
                 "unless they went under 3.0.", found.body
    assert_equal 3, found.evidence.rows.length
    assert_equal "Lows of 15 minutes or more, or under 3.0 mmol/L", found.evidence.lead
  end

  test "dips alone are no pattern" do
    seed(days_back(14), flat(120, every: 5))
    seed(days_back(6), flat(120, every: 5).merge({ 180 => 65, 185 => 65 }))

    assert_nil rule(Insights::Rules::LowDays)
  end

  test "under 3.0 counts however short it was, and is said first" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1 ], flat(120, every: 5).merge({ 180 => 50 }))
    seed([ TODAY - 2, TODAY - 3 ], flat(120, every: 5).merge(low_at(180)))

    found = rule(Insights::Rules::LowDays)

    assert_equal "Three nights this fortnight you went under 3.9 between 3 and 4 am.", found.title
    assert_equal "On one of them you went under 3.0 mmol/L.", found.body
  end

  test "a sensor that went quiet after one low reading is not a long low" do
    shape = flat(120, every: 5).except(*(185..300).step(5).to_a).merge({ 180 => 65 })
    seed(days_back(14), shape)

    assert_nil rule(Insights::Rules::LowDays)
  end

  test "no lows at all is worth saying" do
    seed(days_back(14), flat(120))

    found = rule(Insights::Rules::NoLows)

    assert found
    assert_equal "No lows in this period.", found.title
    assert_equal "Nothing under 3.9 mmol/L.", found.body
    assert_nil found.ask
  end

  test "no lows says nothing when there is no data at all" do
    assert_nil rule(Insights::Rules::NoLows)
  end

  test "no lows says nothing when there were lows" do
    seed(days_back(14), flat(120).merge({ 120 => 50 }))

    assert_nil rule(Insights::Rules::NoLows)
  end

  # ---- 15. meal response by slot (wave 1, SPEC §9) ----------------------

  # A meal at `at` of `grams`, dosed ten minutes before, followed by a rise of
  # `up` mg/dL peaking an hour later.
  def meal_day(at:, grams:, up:, units: 5.0)
    shape = flat(120, every: 5).merge((at...(at + 180)).step(5).to_h { |m|
      [ m, 120 + (up * Math.exp(-(((m - at - 60) / 45.0)**2))).round ]
    })
    doses = [ { minute: at, kind: "carbs", carbs: grams.to_f },
              { minute: at - 10, units: units } ]
    [ shape, doses ]
  end

  def seed_meals(days, breakfast:, dinner:)
    days.each do |date|
      b_shape, b_doses = meal_day(**breakfast)
      d_shape, d_doses = meal_day(**dinner)
      seed([ date ], b_shape.merge(d_shape.select { |m, _| m >= 17 * 60 }),
           treatments: { date => b_doses + d_doses })
    end
  end

  test "a slot that answers the same carbs differently is named, with what a meal there looks like" do
    Current.user.update!(count_carbs: true)
    days = days_back(7)
    seed_meals(days, breakfast: { at: 8 * 60, grams: 50, up: 145 },
                     dinner: { at: 18 * 60, grams: 50, up: 55 })

    found = rule(Insights::Rules::MealResponseBySlot, length: 7)

    assert found
    assert_match(/\ABreakfast rises about (twice|three times) as much as dinner for the same carbs: /,
                 found.title)
    assert_match(/\AA breakfast here is about 50 g and 5 U of insulin\.\z/, found.body)
    assert_match(/Would you look at my ratio for that meal\?/, found.ask)
    assert_equal "Breakfast meals in this period", found.evidence.lead
    assert_equal 7, found.evidence.rows.length
  end

  test "mornings that run high say what breakfast does, in one row" do
    days = days_back(7)
    seed_meals(days, breakfast: { at: 8 * 60, grams: 50, up: 145 },
                     dinner: { at: 18 * 60, grams: 50, up: 55 })
    keys = -> { Insights::Engine.new(context_for(length: 7)).then { it.shown + it.rest }.map(&:rule) }

    Current.user.update!(count_carbs: true)
    row = Insights::Engine.new(context_for(length: 7)).shown.find { it.rule == "time_of_day_highs" }
    assert_match(/ mornings ran above range, /, row.title)
    assert_match(/\ABreakfast rises about .+ per 50 g\.\z/, row.body)
    assert_match(/What would you change\? My breakfast rises about /, row.ask)
    assert_not_includes keys.call, "meal_response_by_slot"

    Current.user.update!(count_carbs: false)
    row = Insights::Engine.new(context_for(length: 7)).shown.find { it.rule == "time_of_day_highs" }
    assert_match(/ stayed in range\.\z/, row.body)
  end

  test "a person who does not log carbs is not told about their carbs" do
    Current.user.update!(count_carbs: false)
    days = days_back(7)
    seed_meals(days, breakfast: { at: 8 * 60, grams: 50, up: 145 },
                     dinner: { at: 18 * 60, grams: 50, up: 55 })

    assert_nil rule(Insights::Rules::MealResponseBySlot, length: 7)
  end

  test "two slots that answer alike say nothing" do
    Current.user.update!(count_carbs: true)
    days = days_back(7)
    seed_meals(days, breakfast: { at: 8 * 60, grams: 50, up: 90 },
                     dinner: { at: 18 * 60, grams: 50, up: 80 })

    assert_nil rule(Insights::Rules::MealResponseBySlot, length: 7)
  end

  test "five meals in a slot are not enough to compare it" do
    Current.user.update!(count_carbs: true)
    days = days_back(5)
    seed_meals(days, breakfast: { at: 8 * 60, grams: 50, up: 145 },
                     dinner: { at: 18 * 60, grams: 50, up: 55 })

    assert_nil rule(Insights::Rules::MealResponseBySlot, length: 5)
  end

  test "meals nobody dosed leave the denominator" do
    Current.user.update!(count_carbs: true)
    days = days_back(7)
    days.each do |date|
      b_shape, = meal_day(at: 8 * 60, grams: 50, up: 145)
      d_shape, = meal_day(at: 18 * 60, grams: 50, up: 55)
      seed([ date ], b_shape.merge(d_shape.select { |m, _| m >= 17 * 60 }),
           treatments: { date => [ { minute: 8 * 60, kind: "carbs", carbs: 50.0 },
                                   { minute: 18 * 60, kind: "carbs", carbs: 50.0 } ] })
    end

    found = rule(Insights::Rules::MealResponseBySlot, length: 7)

    assert found
    assert_match(/\ADinner rose \S+ mmol\/L per 50 g over seven meals\.\z/, found.body)
    assert_equal found.body, found.evidence.counterweight
  end

  # ---- 16. dosing before a meal (wave 1, SPEC §9) -----------------------

  test "the experiment they already ran on pre-bolusing is read back to them" do
    Current.user.update!(count_carbs: true)
    early = days_back(4)
    late = days_back(8) - early
    early.each do |date|
      shape, doses = meal_day(at: 12 * 60 + 30, grams: 60, up: 60)
      seed([ date ], shape, treatments: { date => doses })
    end
    late.each do |date|
      shape, = meal_day(at: 12 * 60 + 30, grams: 60, up: 145)
      seed([ date ], shape,
           treatments: { date => [ { minute: 12 * 60 + 30, kind: "carbs", carbs: 60.0 },
                                   { minute: 12 * 60 + 30, units: 5.0 } ] })
    end

    found = rule(Insights::Rules::DosingBeforeMeal, length: 8)

    assert found
    assert_equal "Lunches you bolused ten minutes before the carbs you logged rose 4.5 mmol/L " \
                 "less than the ones logged together or later, four meals against four.", found.title
    assert_match(/\AThe four logged together or later rose about \S+ mmol\/L\.\z/, found.body)
    # The title's number is the one the rows add up to.
    rises = found.evidence.rows.map { it.meta[/up (\S+) mmol/, 1].to_f }
    assert_in_delta 4.5, rises.last(4).sum / 4 - rises.first(4).sum / 4, 0.11
    assert_match(/Is pre-bolusing something to do more of\?/, found.ask)
    assert_equal "Lunches in this period", found.evidence.lead
    assert_equal 8, found.evidence.rows.length
    assert_match(/bolused 10 minutes before the carbs you logged\.\z/, found.evidence.rows.first.note)
    assert_match(/bolused together with the carbs you logged\.\z/, found.evidence.rows.last.note)
  end

  test "three meals a side are too few to compare" do
    Current.user.update!(count_carbs: true)
    early = days_back(3)
    late = days_back(6) - early
    early.each do |date|
      shape, doses = meal_day(at: 12 * 60 + 30, grams: 60, up: 60)
      seed([ date ], shape, treatments: { date => doses })
    end
    late.each do |date|
      shape, = meal_day(at: 12 * 60 + 30, grams: 60, up: 145)
      seed([ date ], shape,
           treatments: { date => [ { minute: 12 * 60 + 30, kind: "carbs", carbs: 60.0 },
                                   { minute: 12 * 60 + 30, units: 5.0 } ] })
    end

    assert_nil rule(Insights::Rules::DosingBeforeMeal, length: 6)
  end

  test "meals that peaked alike whenever they were dosed say nothing" do
    Current.user.update!(count_carbs: true)
    early = days_back(4)
    late = days_back(8) - early
    early.each do |date|
      shape, doses = meal_day(at: 12 * 60 + 30, grams: 60, up: 100)
      seed([ date ], shape, treatments: { date => doses })
    end
    late.each do |date|
      shape, = meal_day(at: 12 * 60 + 30, grams: 60, up: 105)
      seed([ date ], shape,
           treatments: { date => [ { minute: 12 * 60 + 30, kind: "carbs", carbs: 60.0 },
                                   { minute: 12 * 60 + 30, units: 5.0 } ] })
    end

    assert_nil rule(Insights::Rules::DosingBeforeMeal, length: 8)
  end

  # ---- 17. overnight insulin trend (wave 1, SPEC §9) --------------------

  # A basal profile from `starts_at`, one rate all day.
  def seed_profile(starts_at, rate)
    BasalProfile.create!(starts_at: starts_at.in_time_zone("UTC"),
                         source_uid: "bp-#{starts_at}-#{rate}",
                         schedule: [ { "minutes" => 0, "rate" => rate } ])
  end

  test "a night quietly taking more insulin for the same numbers is named" do
    days = days_back(30)
    seed(days, flat(120, every: 5))
    # The profile doubles overnight a third of the way through the period, and
    # the nights sit exactly where they sat.
    seed_profile(TODAY - 40, 0.5)
    seed_profile(TODAY - 19, 1.0)

    found = rule(Insights::Rules::OvernightInsulinTrend, length: 30)

    assert found
    assert_equal "Your nights are taking 100% more insulin than at the start of this period, " \
                 "for the same numbers.", found.title
    assert_equal "The first ten nights averaged 3 U of insulin; the last ten, 6 U.", found.body
    assert_equal "nights", found.window
    assert_match(/Is that worth looking at\?/, found.ask)
    assert_equal "The last nights of the period", found.evidence.lead
    assert_equal "6 U overnight.", found.evidence.rows.first.note
  end

  test "less insulin for the same numbers is an answer, not a question" do
    days = days_back(30)
    seed(days, flat(120, every: 5))
    seed_profile(TODAY - 40, 1.0)
    seed_profile(TODAY - 19, 0.5)

    found = rule(Insights::Rules::OvernightInsulinTrend, length: 30)

    assert found
    assert_match(/taking 50% less insulin/, found.title)
    assert_nil found.ask
  end

  test "insulin that moved because the nights moved is not a trend" do
    days = days_back(30)
    seed(days, flat(120, every: 5))
    # The nights ran high at the start and came back into range, so the extra
    # insulin has an obvious cause and this rule is not it.
    seed(days_back(30) - days_back(10), flat(120, every: 5).merge(
      (0...(6 * 60)).step(5).to_h { [ it, 300 ] }))
    seed_profile(TODAY - 40, 0.5)
    seed_profile(TODAY - 19, 1.0)

    assert_nil rule(Insights::Rules::OvernightInsulinTrend, length: 30)
  end

  test "more insulin under nights that went up is not the same numbers" do
    seed(days_back(30), flat(120, every: 5))
    seed(days_back(10), flat(120, every: 5).merge((0...(6 * 60)).step(5).to_h { [ it, 160 ] }))
    seed_profile(TODAY - 40, 0.5)
    seed_profile(TODAY - 19, 1.0)

    assert_nil rule(Insights::Rules::OvernightInsulinTrend, length: 30)
  end

  test "a fortnight holds too few nights a third for the comparison" do
    days = days_back(11)
    seed(days, flat(120, every: 5))
    seed_profile(TODAY - 40, 0.5)
    seed_profile(TODAY - 7, 1.0)

    assert_nil rule(Insights::Rules::OvernightInsulinTrend, length: 11)
  end

  # ---- 18. exercise afterglow (wave 1, SPEC §9) -------------------------

  def walk_at(minute) = [ { kind: "temp_target", minute: minute, label: "Walk" } ]

  test "the low that arrives hours after the walk is counted against the days without one" do
    walks = days_back(6)
    quiet = days_back(14) - walks
    # A walk at eleven and a low at four, on four of the six.
    lows = walks.first(4)
    seed(lows, flat(120, every: 5).merge(low_at(16 * 60)),
         treatments: lows.to_h { [ it, walk_at(11 * 60) ] })
    seed(walks - lows, flat(120, every: 5), treatments: (walks - lows).to_h { [ it, walk_at(11 * 60) ] })
    # One quiet day also went low in that stretch, so there is a baseline.
    seed(quiet.first(1), flat(120, every: 5).merge(low_at(16 * 60)))
    seed(quiet.drop(1), flat(120, every: 5))

    found = rule(Insights::Rules::ExerciseAfterglow)

    assert found
    assert_match(/\AIn the eight hours after exercise you went low on four of six sessions, about \w+( times)? as often as on other days\.\z/,
                 found.title)
    assert_equal "The low came about five hours after the start.", found.body
    assert_equal :presets, found.group
    assert_match(/What would you change about the exercise target\?/, found.ask)
    assert_equal "Sessions in this period", found.evidence.lead
    assert_equal 6, found.evidence.rows.length
    assert_equal "Two sessions had no low after them.", found.evidence.counterweight
  end

  test "a low an hour after the walk is said as an hour, not as sixty minutes" do
    walks = days_back(6)
    lows = walks.first(4)
    seed(lows, flat(120, every: 5).merge(low_at(12 * 60)),
         treatments: lows.to_h { [ it, walk_at(11 * 60) ] })
    seed(walks - lows, flat(120, every: 5), treatments: (walks - lows).to_h { [ it, walk_at(11 * 60) ] })
    seed(days_back(14) - walks, flat(120, every: 5))

    assert_equal "The low came about an hour after the start.",
                 rule(Insights::Rules::ExerciseAfterglow).body
  end

  test "lows only ever after a session say so, rather than a ratio of nothing" do
    walks = days_back(6)
    lows = walks.first(4)
    seed(lows, flat(120, every: 5).merge(low_at(16 * 60)),
         treatments: lows.to_h { [ it, walk_at(11 * 60) ] })
    seed(walks - lows, flat(120, every: 5), treatments: (walks - lows).to_h { [ it, walk_at(11 * 60) ] })
    seed(days_back(14) - walks, flat(120, every: 5))

    assert_equal "In the eight hours after exercise you went low on four of six sessions, " \
                 "and never on the days without one.", rule(Insights::Rules::ExerciseAfterglow).title
  end

  test "lows just as common on the quiet days are not the exercise" do
    walks = days_back(6)
    quiet = days_back(14) - walks
    lows = walks.first(4)
    seed(lows, flat(120, every: 5).merge(low_at(16 * 60)),
         treatments: lows.to_h { [ it, walk_at(11 * 60) ] })
    seed(walks - lows, flat(120, every: 5), treatments: (walks - lows).to_h { [ it, walk_at(11 * 60) ] })
    # Every quiet day goes low in the same stretch too.
    seed(quiet, flat(120, every: 5).merge(low_at(16 * 60)))

    assert_nil rule(Insights::Rules::ExerciseAfterglow)
  end

  test "a multiple nobody can hold is said as hardly ever instead" do
    walks = days_back(6)
    quiet = days_back(60) - walks
    lows = walks.first(4)
    seed(lows, flat(120, every: 5).merge(low_at(16 * 60)),
         treatments: lows.to_h { [ it, walk_at(11 * 60) ] })
    seed(walks - lows, flat(120, every: 5), treatments: (walks - lows).to_h { [ it, walk_at(11 * 60) ] })
    # One low in that stretch across fifty-four quiet days: a baseline of 2%,
    # against 67% after a walk, which is a multiple in the thirties.
    seed(quiet.first(1), flat(120, every: 5).merge(low_at(16 * 60)))
    seed(quiet.drop(1), flat(120, every: 5))

    assert_equal "In the eight hours after exercise you went low on four of six sessions, " \
                 "and hardly ever on the days without one.",
                 rule(Insights::Rules::ExerciseAfterglow, length: 60).title
  end

  test "a quick dip after a session is not a low after it, and neither is one after a preset" do
    walks = days_back(6)
    seed(walks, flat(120, every: 5).merge({ 12 * 60 + 30 => 65 }),
         treatments: walks.to_h { [ it, preset_at(11 * 60) ] })
    seed(days_back(14) - walks, flat(120, every: 5))

    assert_nil rule(Insights::Rules::ExerciseAfterglow)
    assert_nil rule(Insights::Rules::PresetsThatEndLow)

    seed(walks, low_at(12 * 60 + 30))
    assert rule(Insights::Rules::ExerciseAfterglow), "the same hour, lasting a quarter of an hour"
    assert rule(Insights::Rules::PresetsThatEndLow)
  end

  test "three sessions are not a habit" do
    walks = days_back(3)
    seed(walks, flat(120, every: 5).merge(low_at(16 * 60)),
         treatments: walks.to_h { [ it, walk_at(11 * 60) ] })
    seed(days_back(14) - walks, flat(120, every: 5))

    assert_nil rule(Insights::Rules::ExerciseAfterglow)
  end

  # ---- 19. presets that end low (wave 1, SPEC §9) -----------------------

  def preset_at(minute, label: "Walk", target: 100.0, percentage: nil, duration: 60)
    [ { kind: "temp_target", minute: minute, label: label, target_low: target,
        percentage: percentage, duration_min: duration } ]
  end

  test "a preset that keeps ending low is named, with what it sets" do
    uses = days_back(8)
    lows = uses.first(5)
    seed(lows, flat(120, every: 5).merge(low_at(13 * 60)),
         treatments: lows.to_h { [ it, preset_at(11 * 60) ] })
    seed(uses - lows, flat(120, every: 5),
         treatments: (uses - lows).to_h { [ it, preset_at(11 * 60) ] })
    seed(days_back(14) - uses, flat(120, every: 5))

    found = rule(Insights::Rules::PresetsThatEndLow)

    assert found
    assert_equal "Your Walk preset ended in a low on five of eight uses.", found.title
    assert_equal "It aims at 5.5 mmol/L.", found.body
    assert_equal :presets, found.group
    assert_equal "walk", found.subject
    assert_match(/Would you change what it sets\?/, found.ask)
    assert_equal "Every Walk in this period", found.evidence.lead
    assert_equal "Three uses did not end low.", found.evidence.counterweight
  end

  test "a preset that scales insulin says so instead" do
    uses = days_back(8)
    lows = uses.first(5)
    doses = ->(days) { days.to_h { [ it, preset_at(11 * 60, target: nil, percentage: 60.0) ] } }
    seed(lows, flat(120, every: 5).merge(low_at(13 * 60)), treatments: doses.call(lows))
    seed(uses - lows, flat(120, every: 5), treatments: doses.call(uses - lows))
    seed(days_back(14) - uses, flat(120, every: 5))

    assert_equal "It runs 60% of your usual insulin.", rule(Insights::Rules::PresetsThatEndLow).body
  end

  test "a preset that carries neither leaves the denominator" do
    uses = days_back(8)
    lows = uses.first(5)
    doses = ->(days) { days.to_h { [ it, preset_at(11 * 60, target: nil) ] } }
    seed(lows, flat(120, every: 5).merge(low_at(13 * 60)), treatments: doses.call(lows))
    seed(uses - lows, flat(120, every: 5), treatments: doses.call(uses - lows))
    seed(days_back(14) - uses, flat(120, every: 5))

    found = rule(Insights::Rules::PresetsThatEndLow)

    assert_equal "Three uses did not end low.", found.body
    assert_equal found.body, found.evidence.counterweight
  end

  test "a preset that ends low less than half the time is not the preset" do
    uses = days_back(8)
    lows = uses.first(3)
    seed(lows, flat(120, every: 5).merge(low_at(13 * 60)),
         treatments: lows.to_h { [ it, preset_at(11 * 60) ] })
    seed(uses - lows, flat(120, every: 5),
         treatments: (uses - lows).to_h { [ it, preset_at(11 * 60) ] })
    seed(days_back(14) - uses, flat(120, every: 5))

    assert_nil rule(Insights::Rules::PresetsThatEndLow)
  end

  test "a preset set on the way down is a response to a low, not a cause of one" do
    uses = days_back(8)
    # "Low treatment" at 12:50, ten minutes before the low it was set for.
    seed(uses, flat(120, every: 5).merge(low_at(13 * 60)),
         treatments: uses.to_h { [ it, preset_at(12 * 60 + 50, label: "Low treatment") ] })
    seed(days_back(14) - uses, flat(120, every: 5))

    assert_nil rule(Insights::Rules::PresetsThatEndLow),
               "the commonest preset anybody has must not be the one this rule accuses"
  end

  test "five uses are not enough to judge a preset" do
    uses = days_back(5)
    seed(uses, flat(120, every: 5).merge(low_at(13 * 60)),
         treatments: uses.to_h { [ it, preset_at(11 * 60) ] })
    seed(days_back(14) - uses, flat(120, every: 5))

    assert_nil rule(Insights::Rules::PresetsThatEndLow)
  end

  test "the two preset rules share a group, so only one of them shows" do
    uses = days_back(8)
    lows = uses.first(5)
    seed(lows, flat(120, every: 5).merge(low_at(13 * 60)),
         treatments: lows.to_h { [ it, preset_at(11 * 60) ] })
    seed(uses - lows, flat(120, every: 5),
         treatments: (uses - lows).to_h { [ it, preset_at(11 * 60) ] })
    seed(days_back(14) - uses, flat(120, every: 5))

    both = [ Insights::Rules::PresetsThatEndLow, Insights::Rules::ExerciseAfterglow ]
             .filter_map { it.new(context_for).call }

    assert_equal 2, both.length, "both fire on this data"
    assert_equal [ :presets ], both.map(&:group).uniq
    shown = Insights::Engine.new(context_for).then { it.shown + it.rest }
    assert_equal 1, shown.count { it.group == :presets }
  end

  # ---- 22. bedtime and night lows (SPEC §9) -----------------------------

  # An evening at `value`, and the next morning's low if there is one. Days are
  # seeded whole, so the shape carries both ends.
  def seed_evenings(values, lows)
    values.each do |date, value|
      shape = flat(130, every: 5).merge((22 * 60 + 30...24 * 60).step(5).to_h { [ it, value ] })
      shape.merge!(low_at(180)) if lows.include?(date - 1)
      seed([ date ], shape)
    end
  end

  test "evenings that started lower and ended low are counted against the higher ones" do
    days = days_back(15)
    lower = days.drop(1).first(7)
    seed_evenings(days.to_h { [ it, lower.include?(it) ? 100 : 170 ] }, lower.first(4))

    found = rule(Insights::Rules::BedtimeAndNightLows, length: 15)

    assert found
    assert_equal "When you were under 7.5 mmol/L around 11 pm, you went low that night four times out of seven, " \
                 "and never when you were higher.", found.title
    assert_equal "Three other nights that started under 7.5 mmol/L had no low.", found.body
    assert_equal "nights", found.window
    assert found.explains
    assert_equal 7, found.evidence.rows.length
    assert_equal "5.5 at 11:00 pm, low at 3:00 am.", found.evidence.rows.first.note
    assert_equal "5.5 at 11:00 pm, no low after it.", found.evidence.rows.last.note
  end

  test "night lows that come whatever the evening was say nothing about bedtime" do
    days = days_back(15)
    lower = days.drop(1).first(7)
    higher = days.drop(8)
    seed_evenings(days.to_h { [ it, lower.include?(it) ? 100 : 170 ] }, lower.first(4) + higher.first(4))

    assert_nil rule(Insights::Rules::BedtimeAndNightLows, length: 15)
  end

  test "a week holds too few evenings on either side" do
    days = days_back(8)
    lower = days.drop(1).first(4)
    seed_evenings(days.to_h { [ it, lower.include?(it) ? 100 : 170 ] }, lower)

    assert_nil rule(Insights::Rules::BedtimeAndNightLows, length: 8)
  end

  test "an evening that was already low is not a forecast" do
    days = days_back(15)
    lower = days.drop(1).first(7)
    seed_evenings(days.to_h { [ it, lower.include?(it) ? 60 : 170 ] }, lower.first(4))

    assert_nil rule(Insights::Rules::BedtimeAndNightLows, length: 15)
  end

  test "a period with nothing in it has no evenings" do
    assert_nil rule(Insights::Rules::BedtimeAndNightLows)
  end

  # ---- a cause goes before a count (SPEC §9) ----------------------------

  def seed_walks_and_lows(other_lows:)
    walks = days_back(6)
    lows = walks.first(4)
    seed(lows, flat(120, every: 5).merge(low_at(16 * 60)), treatments: lows.to_h { [ it, walk_at(11 * 60) ] })
    seed(walks - lows, flat(120, every: 5), treatments: (walks - lows).to_h { [ it, walk_at(11 * 60) ] })
    quiet = days_back(20) - walks
    seed(quiet.first(other_lows), flat(120, every: 5).merge(low_at(180)))
    seed(quiet.drop(other_lows), flat(120, every: 5))
  end

  test "exercise before most of the low days takes the lows spot, and low days waits in the rest" do
    seed_walks_and_lows(other_lows: 3)
    engine = Insights::Engine.new(context_for(length: 20))

    assert_equal "exercise_afterglow", engine.shown.first.rule
    assert_includes engine.rest.map(&:rule), "low_days"
  end

  test "exercise before fewer than half of them leaves low days first" do
    seed_walks_and_lows(other_lows: 6)
    engine = Insights::Engine.new(context_for(length: 20))

    assert_equal "low_days", engine.shown.first.rule
    assert_includes engine.rest.map(&:rule), "exercise_afterglow"
  end

  # ---- 23. highs that will not come down (SPEC §9) ----------------------

  # Above range from 9 am for `minutes`, a reading every five of them.
  def long_high(minutes, value: 230, from: 9 * 60)
    flat(120, every: 5).merge((from..(from + minutes)).step(5).to_h { [ it, value ] })
  end

  test "highs that last over four hours are counted, with nothing under the count" do
    seed(days_back(14).drop(3), flat(120, every: 5))
    seed(days_back(3), long_high(300))
    found = rule(Insights::Rules::LongHighs)

    assert_equal "Three times this fortnight you stayed above 10.0 for over four hours.", found.title
    assert_nil found.body
    assert_equal 3, found.evidence.rows.length
    assert_equal "From 9:00 am to 2:00 pm.", found.evidence.rows.first.note
    assert_equal "about five hours · peak 12.8 mmol/L", found.evidence.rows.first.meta
    assert_equal "Eleven days had no high that long.", found.evidence.counterweight

    in_mgdl = context_for.tap { |context| context.instance_variable_set(:@units, "mgdl") }
    assert_match(/ you stayed above 180 for over four hours\.\z/, Insights::Rules::LongHighs.new(in_mgdl).call.title)
  end

  test "four hours, a break under the line, a quiet sensor and two times are not enough" do
    broken = long_high(300).merge(11 * 60 => 170)
    quiet = long_high(300).reject { |minute, _| minute.between?(11 * 60, 11 * 60 + 40) }
    [ long_high(240), broken, quiet ].each do |shape|
      GlucoseReading.delete_all
      seed(days_back(14), shape)
      assert_nil rule(Insights::Rules::LongHighs)
    end

    GlucoseReading.delete_all
    seed(days_back(14).drop(2), flat(120, every: 5))
    seed(days_back(2), long_high(300))
    assert_nil rule(Insights::Rules::LongHighs)
  end

  test "a high across midnight is one, on the day it began, and a wider range moves the line" do
    evenings = days_back(9).select { ((TODAY - it).to_i % 3) == 1 }
    seed(evenings, flat(120, every: 5).merge((21 * 60...24 * 60).step(5).to_h { [ it, 190 ] }))
    seed(evenings.map { it + 1 }, flat(120, every: 5).merge((0..120).step(5).to_h { [ it, 190 ] }))

    assert_equal evenings, rule(Insights::Rules::LongHighs).evidence.rows.map(&:day)
    wider = context_for.tap { |context| context.instance_variable_set(:@high, 200) }
    assert_nil Insights::Rules::LongHighs.new(wider).call
  end

  # ---- 24. high nights after a late bolus (SPEC §9) ---------------------

  # Two weeks of made-up people. `boluses` answers for an evening, given whether
  # the night after it runs high; `evening` is the glucose from eight o'clock.
  HIGH_NIGHTS = [ 1, 3, 4, 7, 9, 12 ].freeze

  def seed_nights(evening: 120, &boluses)
    days_back(14).each_with_index do |day, back|
      shape = flat(120, every: 5).merge((20 * 60...24 * 60).step(5).to_h { [ it, evening ] })
      shape.merge!((0...5 * 60).step(5).to_h { [ it, 220 ] }) if HIGH_NIGHTS.include?(back)
      seed([ day ], shape, treatments: { day => boluses.call(HIGH_NIGHTS.include?(back - 1), back) })
    end
  end

  def dose(hour, units, **rest) = { minute: hour * 60, units: units, **rest }
  def high_nights = rule(Insights::Rules::LateBolusHighNights)

  test "late dinners before high nights are named, in one line" do
    seed_nights { |high, back| [ dose(high && back != 13 ? 21 : 18, 6.0), dose(22, 0.6) ] }
    found = high_nights

    assert_equal "On five of six high nights, your last big bolus (over 3 U) was after 8 pm.", found.title
    assert_nil found.body
    assert_equal 6, found.evidence.rows.length
    assert_equal "6 U at 9:00 pm.", found.evidence.rows.first.note
    assert_equal "No big bolus from 8 pm to midnight.", found.evidence.rows.last.note
    assert_match(/\Ahigh for 8\d% of the night\z/, found.evidence.rows.first.meta)
    assert_equal "Seven other nights did not run high.", found.evidence.counterweight
  end

  test "a big bolus that was not counted says why in its row" do
    seed_nights { |high, back| high && back != 13 ? [ dose(21, 6.0) ] : [] }
    day = TODAY - 13
    seed([ day ], flat(120, every: 5).merge((20 * 60...24 * 60).step(5).to_h { [ it, 230 ] }), treatments: { day => [ dose(22, 5.0) ] })
    GlucoseReading.where(day: day, measured_at: (day.in_time_zone("UTC") + 20.hours)..).update_all(value_mgdl: 230)

    assert_match(/\AOn five of six high nights, /, high_nights.title)
    assert_equal "5 U at 10:00 pm, already high.", high_nights.evidence.rows.last.note
  end

  test "late dinners every night say nothing about the high ones" do
    seed_nights { [ dose(21, 6.0) ] }
    assert_nil high_nights
  end

  test "an early dinner with small corrections after it is not a late one" do
    seed_nights { |high, _| [ dose(18, 4.0) ] + (high ? [ dose(21, 0.5), dose(22, 3.0) ] : []) }
    assert_nil high_nights
  end

  test "a big correction taken while already high is not what came before it" do
    seed_nights(evening: 230) { |high, _| [ dose(18, 6.0) ] + (high ? [ dose(22, 5.0) ] : []) }
    assert_nil high_nights
  end

  test "a loop's own boluses are not a late dinner, marked as its own or not" do
    seed_nights { |high, _| high ? [ dose(21, 5.0, kind: "smb", automatic: true) ] : [] }
    assert_nil high_nights

    Treatment.delete_all
    GlucoseReading.delete_all
    seed_nights { |high, _| (8..15).map { dose(it, 3.5) } + (high ? [ dose(21, 5.0) ] : []) }
    assert_nil high_nights
  end

  # ---- 20. site age outcome (wave 1, SPEC §9) ---------------------------

  def site_change_on(days)
    days.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      Treatment.import([ { occurred_at: midnight + 480.minutes, day: date, kind: "site_change",
                           label: "Site Change", source_uid: "site-#{date}" } ])
    end
  end

  # A shape that spends `above` minutes of the day over range: the more, the
  # lower its time in range.
  def day_above(above) = flat(120, every: 30).merge((0...above).step(30).to_h { [ it, 260 ] })

  # How many days into its site a date is, on a three-day schedule counted
  # back from today. `days_back` runs backwards, so this does too.
  def site_age_of(date) = ((3 - ((TODAY - date).to_i % 3)) % 3) + 1

  # Day one clean, day two a little above range, day three well above.
  ABOVE_BY_AGE = [ 0, 240, 600 ].freeze

  def seed_sites(days, above_by_age: ABOVE_BY_AGE, first_change: nil)
    changes = days.select { site_age_of(it) == 1 }
    changes = changes.select { it <= first_change } if first_change
    site_change_on(changes)
    days.each { seed([ it ], day_above(above_by_age[site_age_of(it) - 1])) }
  end

  test "the day of a site that goes worst is named, against day one" do
    seed_sites(days_back(24))

    found = rule(Insights::Rules::SiteAgeOutcome, length: 24)

    assert found
    assert_equal "Day three on a site is your lowest: 58% in range against 100% on day one, " \
                 "over eight sites.", found.title
    assert_equal "Zero sites held up on day three.", found.body
    assert_match(/Is it worth changing sites sooner\?/, found.ask)
    assert_equal "Day three on each site", found.evidence.lead
    assert_match(/\Asite changed /, found.evidence.rows.first.meta)
  end

  test "a site whose days hold up is counted against the claim" do
    days = days_back(24)
    site_change_on(days.select { site_age_of(it) == 1 })
    days.each do |date|
      # One site's third day is as good as its first.
      above = site_age_of(date) == 3 && date == TODAY - 1 ? 0 : ABOVE_BY_AGE[site_age_of(date) - 1]
      seed([ date ], day_above(above))
    end

    assert_equal "One site held up on day three.",
                 rule(Insights::Rules::SiteAgeOutcome, length: 24).body
  end

  test "a site that gets better with age is not this pattern" do
    seed_sites(days_back(24), above_by_age: [ 600, 240, 0 ])

    assert_nil rule(Insights::Rules::SiteAgeOutcome, length: 24)
  end

  test "five sites are not enough to judge a schedule" do
    seed_sites(days_back(15))

    assert_nil rule(Insights::Rules::SiteAgeOutcome, length: 15)
  end

  test "days before the first site change belong to a site we cannot see" do
    # The period starts three weeks back; the first change in it is a week in,
    # so the days before it belong to a site whose start is out of view.
    days = days_back(30)
    changes = days.select { site_age_of(it) == 1 && it <= TODAY - 7 }
    site_change_on(changes)
    days.each { seed([ it ], day_above(ABOVE_BY_AGE[site_age_of(it) - 1])) }

    found = rule(Insights::Rules::SiteAgeOutcome, length: 30)

    assert found
    assert(found.evidence.rows.map(&:day).all? { it >= changes.min },
           "a day before the first change we can see is not counted into a bucket")
  end

  # ---- 21. sensor first day (wave 1, SPEC §9) ---------------------------

  def sensor_start_on(days, minute: 8 * 60)
    days.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      Treatment.import([ { occurred_at: midnight + minute.minutes, day: date,
                           kind: "sensor_start", label: "Sensor Start",
                           source_uid: "sensor-#{date}" } ])
    end
  end

  # A day at `value`, with the twelve hours from eight in the morning shifted
  # by `warmup` mg/dL.
  def sensor_day(value, warmup: 0)
    flat(value, every: 5).merge(((8 * 60)...(20 * 60)).step(5).to_h { [ it, value + warmup ] })
  end

  test "sensors that read low before they settle are named, against the days before" do
    starts = days_back(24).select { ((TODAY - it).to_i % 4).zero? }
    seed(days_back(24) - starts, sensor_day(150))
    seed(starts, sensor_day(150, warmup: -30))
    sensor_start_on(starts)

    found = rule(Insights::Rules::SensorFirstDay, length: 24)

    assert found
    assert_equal "Your sensors read low for their first twelve hours, six of six times.", found.title
    assert_equal "About 1.7 mmol/L under the days before, every time.",
                 found.body
    assert_match(/Is that usual for this sensor\?/, found.ask)
    assert_equal "Sensor starts in this period", found.evidence.lead
    assert_match(/\AStarted 8:00 am: \S+ against \S+ the days before\.\z/,
                 found.evidence.rows.first.note)
    assert_equal "1.7 mmol/L under", found.evidence.rows.first.meta
  end

  test "a sensor that read the other way is not said to have read the same" do
    starts = days_back(28).select { ((TODAY - it).to_i % 4).zero? }
    seed(days_back(28) - starts, sensor_day(150))
    seed(starts.drop(1), sensor_day(150, warmup: -30))
    seed(starts.first(1), sensor_day(150, warmup: 18))
    sensor_start_on(starts)

    found = rule(Insights::Rules::SensorFirstDay, length: 28)
    assert_equal "Your sensors read low for their first twelve hours, six of seven times.", found.title
    assert_equal "About 1.7 mmol/L under the days before. One sensor did not read low.", found.body
  end

  test "sensors that read high before they settle say high" do
    starts = days_back(24).select { ((TODAY - it).to_i % 4).zero? }
    seed(days_back(24) - starts, sensor_day(150))
    seed(starts, sensor_day(150, warmup: 30))
    sensor_start_on(starts)

    assert_match(/\AYour sensors read high /, rule(Insights::Rules::SensorFirstDay, length: 24).title)
  end

  test "a difference under a mmol is not worth saying" do
    starts = days_back(24).select { ((TODAY - it).to_i % 4).zero? }
    seed(days_back(24) - starts, sensor_day(150))
    seed(starts, sensor_day(150, warmup: -10))
    sensor_start_on(starts)

    assert_nil rule(Insights::Rules::SensorFirstDay, length: 24)
  end

  test "sensors that disagree with each other say nothing" do
    starts = days_back(24).select { ((TODAY - it).to_i % 4).zero? }
    seed(days_back(24) - starts, sensor_day(150))
    starts.each_with_index do |date, i|
      seed([ date ], sensor_day(150, warmup: i.even? ? -40 : 40))
    end
    sensor_start_on(starts)

    assert_nil rule(Insights::Rules::SensorFirstDay, length: 24)
  end

  test "five sensors are not enough to judge a sensor" do
    starts = days_back(20).select { ((TODAY - it).to_i % 4).zero? }
    seed(days_back(20) - starts, sensor_day(150))
    seed(starts, sensor_day(150, warmup: -30))
    sensor_start_on(starts)

    assert_nil rule(Insights::Rules::SensorFirstDay, length: 20)
  end

  test "a start with no three days behind it cannot be compared" do
    starts = [ TODAY - 1 ]
    seed(starts, sensor_day(150, warmup: -30))
    sensor_start_on(starts)

    assert_nil rule(Insights::Rules::SensorFirstDay, length: 3)
  end

  # ---- 4. toughest weekday ---------------------------------------------

  # The rewrite (SPEC §9): the two numbers move into the title, and the body
  # names the shape those days took.
  test "a weekday clearly harder than the rest carries its numbers, and its evenings" do
    seed(days_back(90), flat(120))
    mondays = days_back(90).select(&:monday?)
    seed(mondays, flat(260))

    found = rule(Insights::Rules::ToughestWeekday, length: 90)

    assert found
    assert_equal "Mondays ran 0% in range against 100% on your other days.", found.title
    assert_equal "13 of the 13 Mondays ran above range in the evening.", found.body
    assert_equal "monday", found.subject
    assert_operator found.rank, :>=, 40
    assert_equal "Your other days averaged 100%.", found.evidence.counterweight
  end

  test "a hard weekday whose shape is lows says when they happened" do
    seed(days_back(90), flat(120))
    # Every Monday spends the afternoon under range: the day's own low, and
    # nothing above range at all, so lows win the lever.
    mondays = days_back(90).select(&:monday?)
    seed(mondays, flat(120).merge((13 * 60...17 * 60).step(30).to_h { [ it, 55 ] }))

    found = rule(Insights::Rules::ToughestWeekday, length: 90)

    assert found
    assert_equal "13 of the 13 Mondays had a low, around 1 pm.", found.body
  end

  test "a hard weekday with no shape to name leaves the denominator" do
    seed(days_back(90), flat(120))
    # Mondays sit just above range all morning: no lows, and the evening is
    # in range, so neither side of the lever reaches half the Mondays.
    mondays = days_back(90).select(&:monday?)
    seed(mondays, flat(120).merge((0...(17 * 60)).step(30).to_h { [ it, 200 ] }))

    found = rule(Insights::Rules::ToughestWeekday, length: 90)

    assert found
    assert_equal "Your other days averaged 100%.", found.body
    assert_equal found.body, found.evidence.counterweight
  end

  # Every Monday as hard as a Monday can be: what is missing is the weeks.
  test "a month holds too few of any weekday to say one is harder" do
    seed(days_back(90), flat(120))
    seed(days_back(90).select(&:monday?), flat(260))

    [ 7, 14, 30, 83 ].each do |length|
      assert_nil rule(Insights::Rules::ToughestWeekday, length: length), "#{length} days"
    end
    assert rule(Insights::Rules::ToughestWeekday, length: 84)
  end

  test "a weekday the sensor saw eight times is not judged, and nine times is" do
    seed(days_back(90).reject(&:monday?), flat(120))
    mondays = days_back(90).select(&:monday?)
    seed(mondays.first(8), flat(260))
    assert_nil rule(Insights::Rules::ToughestWeekday, length: 90)

    seed([ mondays[8] ], flat(260))
    assert_equal "monday", rule(Insights::Rules::ToughestWeekday, length: 90).subject
  end

  # Four Mondays wholly above range pull the average of thirteen thirty points
  # down, and nine Mondays were like any other day.
  test "a few terrible Mondays are not a hard weekday" do
    seed(days_back(90), flat(120))
    seed(days_back(90).select(&:monday?).first(4), flat(260))

    assert_nil rule(Insights::Rules::ToughestWeekday, length: 90)
  end

  test "an ignored weekday gives the next one its turn, and stays in the average" do
    seed(days_back(90), flat(120))
    seed(days_back(90).select(&:monday?), flat(260))
    seed(days_back(90).select(&:tuesday?), flat(120).merge((0...720).step(30).to_h { [ it, 260 ] }))

    found = Insights::Rules::ToughestWeekday.new(context_for(length: 90), skip: [ "monday" ]).call

    assert_equal "tuesday", found.subject
    assert_equal "Tuesdays ran 50% in range against 83% on your other days.", found.title
  end

  # The lowest of seven averages is always somebody. Weekdays drawn from one
  # and the same spread have to stay quiet nearly every time.
  test "weekdays that differ only by chance are rarely called hard" do
    random = Random.new(20_260_821)
    dates = days_back(90)
    window = window_of(90)
    called = 200.times.count do
      stats = dates.map do |date|
        noise = Math.sqrt(-2 * Math.log(1 - random.rand)) * Math.cos(2 * Math::PI * random.rand)
        DayStat.new(day: date, readings_count: 288, expected_count: 288, sensor_pct: 100.0,
                    pct_target: (70 + 12 * noise).clamp(0, 100), avg_mgdl: 150.0, sd_mgdl: 40.0)
      end
      context = Insights::Context.new(window: window, dates: window.to_a, stats: stats, low: LOW, high: HIGH,
                                      units: @user.units, zones: "UTC")
      Insights::Rules::ToughestWeekday.new(context).call
    end

    assert_operator called, :<=, 20, "a tenth at most, as for every rule (SPEC §12)"
  end

  test "a gap of more than ten points fires" do
    seed(days_back(90), flat(120))
    # a mild Monday: still mostly in range
    mondays = days_back(90).select(&:monday?)
    seed(mondays, flat(120).merge((0...1440).step(300).to_h { [ it, 260 ] }))

    found = rule(Insights::Rules::ToughestWeekday, length: 90)

    assert found, "a seventeen point gap should fire"
  end

  # ---- 6. dawn climb ---------------------------------------------------

  # The rewrite (SPEC §9): the numbers are in the title, and the body says
  # whether anything was eaten or given in front of the climb.
  DAWN = { 4 * 60 => 110, 8 * 60 => 200 }.freeze

  # Somebody who counts carbs and had lunch: the diary was being kept that day.
  def lunches(days) = days.to_h { [ it, [ { minute: 12 * 60 + 30, kind: "carbs", carbs: 50.0 } ] ] }

  test "a morning climb carries its two numbers, and the body says nothing led to it" do
    Current.user.update!(count_carbs: true)
    seed(days_back(14), flat(110).merge(DAWN), treatments: lunches(days_back(14)))

    found = rule(Insights::Rules::DawnClimb)

    assert found
    assert_equal "Your glucose climbs from 6.1 at 4 am to 11.1 by 8 am, most mornings.",
                 found.title
    assert_equal "On 14 of those 14 mornings there were no carbs and no bolus logged.",
                 found.body
    assert_match(/dawn phenomenon/, found.ask)
    assert_equal "mornings", found.window
    assert_equal "Zero mornings did not climb.", found.evidence.counterweight
  end

  test "a climb on fewer than half the mornings says how many, and counts only the measured ones" do
    # Five mornings climb, six do not, and six more had the sensor off before
    # six: those last ones lift the eight o'clock median without ever being a
    # morning the rule can count, which is how the two sides come apart.
    climbing = days_back(5)
    flat_ones = days_back(11) - climbing
    unmeasured = days_back(17) - days_back(11)
    Current.user.update!(count_carbs: true)
    seed(climbing, flat(110).merge({ 4 * 60 => 110, 8 * 60 => 300 }), treatments: lunches(climbing))
    seed(flat_ones, flat(110).merge({ 4 * 60 => 110, 8 * 60 => 140 }))
    seed(unmeasured, flat(110).except(210, 240, 270).merge({ 8 * 60 => 400 }))

    found = rule(Insights::Rules::DawnClimb, length: 17)

    assert found
    assert_equal "Your glucose climbs from 6.1 at 4 am to 16.6 by 8 am, on five of eleven mornings.",
                 found.title
    assert_equal "On five of those five mornings there were no carbs and no bolus logged.",
                 found.body
    assert_equal "Six mornings did not climb.", found.evidence.counterweight
  end

  test "with carbs not counted a climb says nothing about food, and asks nothing about basal" do
    Current.user.update!(count_carbs: false)
    seed(days_back(14), flat(110).merge(DAWN), treatments: lunches(days_back(14)))

    found = rule(Insights::Rules::DawnClimb)

    assert_equal "Zero mornings did not climb.", found.body
    assert_equal "My glucose climbs from 6.1 to 11.1 between 4 and 8 am. What could be causing it?", found.ask
  end

  # The switch stays on once somebody has touched it, logging or not.
  test "carb counting left on by somebody who stopped logging is no proof of an empty breakfast" do
    Current.user.update!(count_carbs: true)
    seed(days_back(14), flat(110).merge(DAWN))

    found = rule(Insights::Rules::DawnClimb)

    assert_equal "Zero mornings did not climb.", found.body
    assert_no_match(/basal/, found.ask)
  end

  test "breakfast before eight is not a dawn climb the body can claim" do
    days = days_back(14)
    eaten = days.to_h { [ it, [ { minute: 7 * 60, kind: "carbs", carbs: 40.0 } ] ] }
    seed(days, flat(110).merge(DAWN), treatments: eaten)

    assert_equal "Zero mornings did not climb.", rule(Insights::Rules::DawnClimb).body
  end

  test "four climbing mornings are too few for the body to claim anything" do
    seed(days_back(4), flat(110).merge(DAWN))

    found = rule(Insights::Rules::DawnClimb)

    assert found
    assert_equal "Zero mornings did not climb.", found.body
    assert_equal found.body, found.evidence.counterweight
  end

  # Up from four, a little over a mmol/L by six, and two and a half by eight.
  EARLY = { 4 * 60 => 110, 5 * 60 => 120, 6 * 60 => 135, 7 * 60 => 150, 8 * 60 => 160 }.freeze
  HIGH_MORNING = (8 * 60 + 30...11 * 60).step(30).to_h { [ it, 260 ] }.freeze

  test "a climb under way by six says so, and goes ahead of the mornings that ran high" do
    seed(days_back(14), flat(110).merge(EARLY).merge(HIGH_MORNING))

    found = rule(Insights::Rules::DawnClimb)
    engine = Insights::Engine.new(context_for)

    assert found.explains
    assert_equal "On 14 of those 14 mornings you were already up 1.0 mmol/L or more by 6 am.", found.body
    assert_includes engine.shown.map(&:rule), "dawn_climb"
    assert_includes engine.rest.map(&:rule), "time_of_day_highs"
  end

  test "a night that is flat until breakfast leaves the mornings that ran high first" do
    shape = flat(110).merge({ 7 * 60 => 115, 8 * 60 => 170 }).merge(HIGH_MORNING)
    seed(days_back(14), shape)

    engine = Insights::Engine.new(context_for)

    assert_not rule(Insights::Rules::DawnClimb).explains
    assert_includes engine.shown.map(&:rule), "time_of_day_highs"
    assert_includes engine.rest.map(&:rule), "dawn_climb"
  end

  test "a climb out of a treated low, or after something logged before six, is not one that began by itself" do
    seed(days_back(14), flat(110).merge(EARLY).merge({ 3 * 60 + 30 => 60 }))
    assert_not rule(Insights::Rules::DawnClimb).explains

    [ { minute: 5 * 60, kind: "carbs", carbs: 20.0 }, { minute: 5 * 60, units: 3.0 } ].each do |early|
      [ DayStat, GlucoseReading, Treatment ].each(&:delete_all)
      seed(days_back(14), flat(110).merge(EARLY), treatments: days_back(14).to_h { [ it, [ early ] ] })
      assert_not rule(Insights::Rules::DawnClimb).explains, early.inspect
    end
  end

  test "mornings whose bolus timing is known keep their place in front of the climb" do
    late, soon = days_back(14).partition.with_index { |_, i| i < 9 }
    meal = ->(dosed) { [ { minute: 7 * 60, kind: "carbs", carbs: 50.0 }, { minute: 7 * 60 + dosed, units: 5.0 } ] }
    seed(late, flat(110).merge(EARLY).merge(HIGH_MORNING), treatments: late.to_h { [ it, meal.(10) ] })
    seed(soon, flat(110).merge(EARLY), treatments: soon.to_h { [ it, meal.(-15) ] })

    assert rule(Insights::Rules::DawnClimb).explains
    assert_includes Insights::Engine.new(context_for).shown.map(&:rule), "time_of_day_highs"
  end

  test "a climb under two mmol is not a climb" do
    shape = flat(110).merge({ 4 * 60 => 110, 8 * 60 => 140 })
    seed(days_back(14), shape)

    assert_nil rule(Insights::Rules::DawnClimb)
  end

  # ---- 7. rebound highs ------------------------------------------------

  # The rewrite (SPEC §9): episodes, as the rows are, and the body compares the
  # grams that went into each side.
  REBOUND = { 120 => 55, 125 => 58, 180 => 260 }.freeze
  STAYED  = { 120 => 55, 125 => 58 }.freeze

  # Sugar taken the moment the low bottomed out.
  def treatment(grams) = [ { minute: 125, kind: "carbs", carbs: grams.to_f } ]

  test "lows that turn into highs are counted as episodes, and the body weighs what treated them" do
    up = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    down = [ TODAY - 5, TODAY - 6 ]
    seed(up, flat(120).merge(REBOUND), treatments: up.to_h { [ it, treatment(32) ] })
    seed(down, flat(120).merge(STAYED), treatments: down.to_h { [ it, treatment(16) ] })
    seed(days_back(14) - up - down, flat(120))

    found = rule(Insights::Rules::ReboundHighs)

    assert found
    assert_equal "Three of your five lows turned into a high within two hours.", found.title
    assert_equal "The lows that turned into a high were treated with about 30 g; " \
                 "the two that stayed in range with about 15 g. " \
                 "You were usually back in range after about 30 minutes.", found.body
    assert_match(/\AThree times in the last 2 weeks/, found.ask)
    assert_equal 44, found.rank
    assert_equal "Two other lows did not turn into a high.", found.evidence.counterweight
  end

  test "lows nobody logged a treatment for leave the denominator" do
    up = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(up, flat(120).merge(REBOUND))
    seed([ TODAY - 5, TODAY - 6 ], flat(120).merge(STAYED))
    seed(days_back(14) - up - [ TODAY - 5, TODAY - 6 ], flat(120))

    found = rule(Insights::Rules::ReboundHighs)

    assert_equal "Two other lows did not turn into a high. " \
                 "You were usually back in range after about 30 minutes.", found.body
    assert_equal "Two other lows did not turn into a high.", found.evidence.counterweight
  end

  test "the body counts every low that stayed down, not only the treated ones" do
    up = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    down = [ TODAY - 5, TODAY - 6, TODAY - 7 ]
    seed(up, flat(120).merge(REBOUND), treatments: up.to_h { [ it, treatment(32) ] })
    # Two of the three quiet lows were treated with sugar; the third was not,
    # and the sentence still counts all three, as the grey line does.
    seed(down, flat(120).merge(STAYED), treatments: down.first(2).to_h { [ it, treatment(16) ] })
    seed(days_back(14) - up - down, flat(120))

    found = rule(Insights::Rules::ReboundHighs)

    assert_equal "The lows that turned into a high were treated with about 30 g; " \
                 "the three that stayed in range with about 15 g. " \
                 "You were usually back in range after about 30 minutes.", found.body
    assert_equal "Three other lows did not turn into a high.", found.evidence.counterweight
  end

  test "with nothing logged the rebound body asks what was still on its way" do
    up = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(up, flat(120).merge(REBOUND))
    seed(days_back(14) - up, flat(120))
    # The high lands at three; the loop was carrying two units at the time.
    seed_on_board(up, { 180 => 2.2 })
    seed_on_board(days_back(14) - up, { 180 => 0.5 })

    assert_equal "On three of them the loop still had 2.2 U or more working when the high came, " \
                 "against about 0.5 U usually. You were usually back in range after about 30 minutes.",
                 rule(Insights::Rules::ReboundHighs).body
  end

  test "one treated low on the quiet side is too few to compare" do
    up = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    down = [ TODAY - 5, TODAY - 6 ]
    seed(up, flat(120).merge(REBOUND), treatments: up.to_h { [ it, treatment(32) ] })
    seed(down, flat(120).merge(STAYED), treatments: { down.first => treatment(16) })
    seed(days_back(14) - up - down, flat(120))

    assert_match(/\ATwo other lows did not turn into a high\./, rule(Insights::Rules::ReboundHighs).body)
  end

  test "a high more than two hours after a low is not a rebound" do
    shape = flat(120).merge({ 120 => 55, 125 => 58, 400 => 260 })
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ], shape)
    seed(days_back(14) - [ TODAY - 1, TODAY - 2, TODAY - 3 ], flat(120))

    assert_nil rule(Insights::Rules::ReboundHighs)
  end

  test "two rebounds are not yet a habit" do
    shape = flat(120).merge(REBOUND)
    seed([ TODAY - 1, TODAY - 2 ], shape)
    seed(days_back(14) - [ TODAY - 1, TODAY - 2 ], flat(120))

    assert_nil rule(Insights::Rules::ReboundHighs)
  end

  test "a dip that is followed by a high is not a low that turned into one" do
    up = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    seed(up, flat(120, every: 5).merge(low_at(120)).merge({ 180 => 260 }))
    seed([ TODAY - 5, TODAY - 6 ], flat(120, every: 5).merge({ 120 => 65, 180 => 260 }))
    seed(days_back(14) - up - [ TODAY - 5, TODAY - 6 ], flat(120, every: 5))

    found = rule(Insights::Rules::ReboundHighs)

    assert_equal "Three of your three lows turned into a high within two hours.", found.title
    assert_equal "Zero other lows did not turn into a high. " \
                 "You were usually back in range after about 15 minutes.", found.body
  end

  test "three rebounds among many lows are chance, and one in five is not" do
    up = days_back(3)
    seed(up, flat(120).merge(REBOUND))
    seed(days_back(15) - up, flat(120).merge(STAYED))
    assert_equal "Three of your 15 lows turned into a high within two hours.",
                 rule(Insights::Rules::ReboundHighs, length: 30).title

    seed([ TODAY - 15 ], flat(120).merge(STAYED))
    assert_nil rule(Insights::Rules::ReboundHighs, length: 30)
  end

  # ---- 8. lows after big boluses ---------------------------------------

  # The rewrite (SPEC §9): the title counted low readings while the rows counted
  # boluses. It now counts the pairs, and the body says what each dose covered.
  #
  # `low` gives the day a low at ten in the morning, two hours after the dose;
  # `carbs` puts a meal beside the dose so the lever has something to compare.
  def big_dose_day(low:, carbs: nil, units: 9.0)
    doses = [ { minute: 480, units: units } ]
    doses << { minute: 480, kind: "carbs", carbs: carbs.to_f } if carbs
    [ low ? flat(120).merge(low_at(600)) : flat(120), doses ]
  end

  def seed_big_doses(spec)
    spec.each do |date, options|
      shape, doses = big_dose_day(**options)
      seed([ date ], shape, treatments: { date => doses })
    end
  end

  test "big doses that ended low are counted as pairs, and the body says what they covered" do
    low_days = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    fine_days = [ TODAY - 5, TODAY - 6, TODAY - 7 ]
    spec = low_days.to_h { [ it, { low: true, carbs: 32 } ] }
                   .merge(fine_days.to_h { [ it, { low: false, carbs: 78 } ] })
    # Small doses everywhere else, so the median stays low and nine units is large.
    spec.merge!((days_back(14) - low_days - fine_days).to_h { [ it, { low: false, units: 2.0 } ] })
    seed_big_doses(spec)

    found = rule(Insights::Rules::LowsAfterBigBoluses)

    assert found
    assert_equal "Three of your six boluses over 3 U ended in a low within three hours.",
                 found.title
    assert_equal "The three that ended low covered meals of about 30 g; " \
                 "the three that did not, about 80 g.", found.body
    assert_match(/\AThree of my lows came within three hours/, found.ask)
    assert_equal 44, found.rank
    assert_equal "Three other large boluses did not end low.", found.evidence.counterweight
  end

  test "big doses with nothing logged beside them leave the denominator" do
    low_days = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    spec = low_days.to_h { [ it, { low: true } ] }
    spec.merge!((days_back(14) - low_days).to_h { [ it, { low: false, units: 2.0 } ] })
    seed_big_doses(spec)

    found = rule(Insights::Rules::LowsAfterBigBoluses)

    assert_equal "Zero other large boluses did not end low.", found.body
    assert_equal found.body, found.evidence.counterweight
  end

  test "the loop's own micro-doses do not decide what counts as large" do
    low_days = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    spec = low_days.to_h { [ it, { low: true, carbs: 32 } ] }
    spec.merge!((days_back(14) - low_days).to_h { [ it, { low: false, units: 6.0 } ] })
    seed_big_doses(spec)
    # Thirty SMBs of a fifth of a unit each. Pooled, they would drag the median
    # to 0.2 and make "large" mean 0.3 U; the rule never sees them.
    days_back(14).each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      Treatment.import((0...30).map { |i|
        { occurred_at: midnight + (i * 20).minutes, day: date, kind: "smb", insulin: 0.2,
          automatic: true, source_uid: "smb-#{date}-#{i}" }
      })
    end

    found = rule(Insights::Rules::LowsAfterBigBoluses)

    assert found
    assert_match(/boluses over 9 U /, found.title)
  end

  test "with nothing logged the big-bolus body asks how much was still working" do
    low_days = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    spec = low_days.to_h { [ it, { low: true } ] }
    spec.merge!((days_back(14) - low_days).to_h { [ it, { low: false, units: 2.0 } ] })
    seed_big_doses(spec)
    # The low starts at ten; after a large dose it takes two units to be worth
    # a sentence, and the loop says there were three.
    seed_on_board(low_days, { 600 => 3.0 })
    seed_on_board(days_back(14) - low_days, { 600 => 1.0 })

    assert_equal "On three of them more than 3 U was still working when the low began, " \
                 "against about 1 U usually.",
                 rule(Insights::Rules::LowsAfterBigBoluses).body
  end

  test "two covered doses on the quiet side are too few to compare" do
    low_days = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    fine_days = [ TODAY - 5, TODAY - 6 ]
    spec = low_days.to_h { [ it, { low: true, carbs: 32 } ] }
                   .merge(fine_days.to_h { [ it, { low: false, carbs: 78 } ] })
    spec.merge!((days_back(14) - low_days - fine_days).to_h { [ it, { low: false, units: 2.0 } ] })
    seed_big_doses(spec)

    assert_equal "Two other large boluses did not end low.",
                 rule(Insights::Rules::LowsAfterBigBoluses).body
  end

  test "a quick dip after a big dose is not a low after it" do
    big = [ TODAY - 1, TODAY - 2, TODAY - 3 ]
    big.each { |date| seed([ date ], flat(120, every: 5).merge({ 600 => 65 }), treatments: { date => [ { minute: 480, units: 9.0 } ] }) }
    small = days_back(14) - big
    seed(small, flat(120, every: 5), treatments: small.to_h { [ it, [ { minute: 480, units: 2.0 } ] ] })

    assert_nil rule(Insights::Rules::LowsAfterBigBoluses)
  end

  test "three lows among many big doses are chance, and one in five is not" do
    small = (20...50).to_h { [ TODAY - it, { low: false, units: 2.0 } ] }
    big = days_back(15).each_with_index.to_h { |date, i| [ date, { low: i < 3 } ] }
    seed_big_doses(small.merge(big))
    assert_equal "Three of your 15 boluses over 3 U ended in a low within three hours.",
                 rule(Insights::Rules::LowsAfterBigBoluses, length: 60).title

    seed_big_doses({ TODAY - 15 => { low: false } })
    assert_nil rule(Insights::Rules::LowsAfterBigBoluses, length: 60)
  end

  test "a low long after a big dose is not blamed on it" do
    days_back(14).each do |date|
      seed([ date ], flat(120).merge(low_at(1400)),
           treatments: { date => [ { minute: 60, units: 9.0 } ] })
    end

    assert_nil rule(Insights::Rules::LowsAfterBigBoluses)
  end

  # ---- 9. weekend gap -------------------------------------------------

  # The rewrite (SPEC §9): the gap moves into the title, and the body says when
  # the day's first meal happened and when it was dosed.
  #
  # `at` is the meal's minute; `dosed` is how many minutes before it the bolus
  # went in.
  def first_meal(at:, dosed:)
    [ { minute: at, kind: "carbs", carbs: 40.0 }, { minute: at - dosed, units: 4.0 } ]
  end

  test "a weekend unlike the week carries the gap, and the body says when the day started" do
    weekend, weekday = days_back(28).partition { it.saturday? || it.sunday? }
    seed(weekday, flat(120), treatments: weekday.to_h { [ it, first_meal(at: 450, dosed: 15) ] })
    seed(weekend, flat(260), treatments: weekend.to_h { [ it, first_meal(at: 630, dosed: 0) ] })

    found = rule(Insights::Rules::WeekendGap, length: 28)

    assert found
    assert_equal "Weekends ran 100 points lower in range than weekdays.", found.title
    assert_equal "The first meal came about three hours later on weekends and was bolused " \
                 "together with the carbs you logged, against 15 minutes before the carbs you " \
                 "logged on weekdays.", found.body
    assert_equal "Weekdays averaged 100%.", found.evidence.counterweight
  end

  test "a weekend that starts at the same hour says only how it was dosed" do
    weekend, weekday = days_back(28).partition { it.saturday? || it.sunday? }
    seed(weekday, flat(120), treatments: weekday.to_h { [ it, first_meal(at: 450, dosed: 15) ] })
    seed(weekend, flat(260), treatments: weekend.to_h { [ it, first_meal(at: 460, dosed: 0) ] })

    assert_equal "The first meal was bolused together with the carbs you logged on weekends, " \
                 "against 15 minutes before the carbs you logged on weekdays.",
                 rule(Insights::Rules::WeekendGap, length: 28).body
  end

  test "ten days hold too few weekend days for the lever" do
    weekend, weekday = days_back(10).partition { it.saturday? || it.sunday? }
    seed(weekday, flat(120), treatments: weekday.to_h { [ it, first_meal(at: 450, dosed: 15) ] })
    seed(weekend, flat(260), treatments: weekend.to_h { [ it, first_meal(at: 630, dosed: 0) ] })

    found = rule(Insights::Rules::WeekendGap, length: 10)

    assert_equal "Weekdays averaged 100%.", found.body
    assert_equal found.body, found.evidence.counterweight
  end

  test "a weekend better than the week says so" do
    weekend, weekday = days_back(14).partition { it.saturday? || it.sunday? }
    seed(weekday, flat(260))
    seed(weekend, flat(120))

    assert_equal "Weekends ran 100 points higher in range than weekdays.",
                 rule(Insights::Rules::WeekendGap).title
  end

  test "a weekend much like the week is not news" do
    seed(days_back(14), flat(120))

    assert_nil rule(Insights::Rules::WeekendGap)
  end

  # ---- 10. best stretch -----------------------------------------------

  test "a run of four good days is celebrated, with no question" do
    seed(days_back(14), flat(260))
    good = [ TODAY - 2, TODAY - 3, TODAY - 4, TODAY - 5 ]
    seed(good, flat(120))

    found = rule(Insights::Rules::BestStretch)

    assert found
    assert_equal "Your best stretch: 4 days in a row.", found.title
    assert_equal "From 16 Aug to 19 Aug, all above 70%.", found.body
    assert_nil found.ask
  end

  test "three good days in a row is not yet a stretch" do
    seed(days_back(14), flat(260))
    seed([ TODAY - 2, TODAY - 3, TODAY - 4 ], flat(120))

    assert_nil rule(Insights::Rules::BestStretch)
  end

  test "a day hidden by its tag ends the run, because the days either side are not in a row" do
    seed(days_back(14), flat(260))
    seed(days_back(9), flat(120))
    window = window_of(14)
    hiding = ->(day) {
      dates = window.to_a - [ day ]
      Insights::Rules::BestStretch.new(Insights::Context.new(
        window: window, dates: dates, stats: DayStat.where(day: dates).order(:day).to_a,
        low: LOW, high: HIGH, units: "mmol", zones: "UTC")).call
    }

    assert_equal "Your best stretch: 5 days in a row.", hiding.(TODAY - 5).title
    assert_equal "From 17 Aug to 21 Aug, all above 70%.", hiding.(TODAY - 5).body
    assert_equal "Your best stretch: 9 days in a row.", hiding.(TODAY - 12).title
  end

  # ---- 12. sensor gaps ------------------------------------------------

  # The rewrite (SPEC §9): the title says what we could see, and the body says
  # where the gaps were — a sensor that drops out every night is slept on.
  test "poor sensor wear says how much we saw, and where the gaps were" do
    # A five-minute sensor that came on at eight each morning. The cadence is
    # detected from the gaps, so wear is measured against 288 readings. The
    # window ends yesterday: today is half a day and reads as fully covered.
    seed(days_back(14, from: TODAY - 1), ((8 * 60)...1440).step(5).to_h { [ it, 120 ] })

    found = rule(Insights::Rules::SensorGaps, ending: TODAY - 1)

    assert found
    assert_equal "We could see 67% of this period.", found.title
    assert_equal "The gaps were mostly between midnight and six, on 14 nights.", found.body
    assert_equal 50, found.rank
    assert_nil found.ask
    assert_equal "Zero days were fully covered.", found.evidence.counterweight
  end

  test "gaps spread through the day leave the denominator" do
    # Only the first six hours of each day were seen: what is missing is spread
    # over the other three parts, and no one of them holds half of it.
    seed(days_back(14), (0...(6 * 60)).step(5).to_h { [ it, 120 ] })

    found = rule(Insights::Rules::SensorGaps)

    assert found
    assert_equal "Zero days were fully covered.", found.body
    assert_equal found.body, found.evidence.counterweight
  end

  test "good sensor wear says nothing" do
    seed(days_back(14), flat(120, every: 5))

    assert_nil rule(Insights::Rules::SensorGaps)
  end

  # Every counterweight has to agree with its own count.
  # "One days were fully covered" shipped for a fortnight before a fixture
  # happened to land on it.
  test "a count of one reads as one" do
    seed(days_back(14), flat(120, every: 5))
    # Thirteen nights low, one not: every lows counterweight lands on one.
    seed(days_back(13), flat(120, every: 5).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    assert_equal "One night had nothing under 3.9 mmol/L.",
                 rule(Insights::Rules::LowDays).evidence.counterweight
  end
end
