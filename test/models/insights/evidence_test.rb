require "test_helper"

# What sits behind each of the thirteen rules (SPEC §8.4.2). A pattern row used
# to be a dead statement; every one of them now has to be able to show the days
# it was computed from, in the right order, with the right moment marked — and
# to say how many days it did not name.
class Insights::EvidenceTest < ActiveSupport::TestCase
  LOW = 70.0
  HIGH = 180.0
  TODAY = Date.new(2026, 8, 21) # a Friday

  setup do
    @user = create_user(timezone: "UTC", low_mgdl: LOW, high_mgdl: HIGH)
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  # ---- fixtures ---------------------------------------------------------

  def seed(days, shape, treatments: {})
    days.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import(shape.map { |minute, value|
        { measured_at: midnight + minute.minutes, value_mgdl: value,
          source_uid: "r-#{date}-#{minute}", day: date }
      })
      Array(treatments[date]).each_with_index do |entry, index|
        Treatment.import([ { occurred_at: midnight + entry[:minute].minutes, day: date,
                             kind: entry[:kind] || "bolus", insulin: entry[:units],
                             carbs: entry[:carbs], source_uid: "t-#{date}-#{index}" } ])
      end
      DayStat.recompute(date, user: @user)
    end
  end

  def flat(value, every: 30) = (0...1440).step(every).to_h { [ it, value ] }

  def days_back(count, from: TODAY) = (0...count).map { from - it }

  def context_for(length: 14, previous: nil)
    window = Window.new(end_date: TODAY, days: length, today: TODAY)
    stats = DayStat.between(window.start_date, window.end_date).to_a
    Insights::Context.new(window: window, dates: window.to_a, stats: stats,
                          low: LOW, high: HIGH, units: "mmol", timezone: "UTC",
                          previous: previous, previous_stats: nil)
  end

  # Runs the rule and returns its candidate, so `evidence` is reached the way
  # the view reaches it.
  def found(klass, **options)
    klass.new(context_for(**options)).call
  end

  def evidence_of(klass, **options) = found(klass, **options)&.evidence

  # ---- 1. time of day highs ---------------------------------------------

  test "the highs rule shows the days that ran high, worst first, with the peak marked" do
    # Eight afternoons above range, six in range; lunch logged on the high ones.
    high = flat(120).merge((11 * 60...17 * 60).step(30).to_h { [ it, 260 ] })
    high[12 * 60 + 30] = 290
    seed(days_back(8), high, treatments: days_back(8).index_with { [ { minute: 750, carbs: 55.0 } ] })
    seed((8...14).map { TODAY - it }, flat(120))

    candidate = found(Insights::Rules::TimeOfDayHighs)
    evidence = candidate.evidence

    assert_equal "Days behind this", evidence.lead
    assert_equal 8, evidence.rows.length
    assert_equal "100% of the window above range.", evidence.rows.first.note
    assert_equal "peak 16.1 mmol/L at 12:30 pm · 55 g logged", evidence.rows.first.meta
    assert_equal 750, evidence.rows.first.focus_minute
    assert_equal "Six afternoons in this period stayed in range.", evidence.counterweight
    assert_equal "afternoon", candidate.subject
    assert_equal "afternoons", candidate.window
  end

  test "a high window with nothing logged in it says so" do
    high = flat(120).merge((11 * 60...17 * 60).step(30).to_h { [ it, 260 ] })
    seed(days_back(14), high)

    evidence = evidence_of(Insights::Rules::TimeOfDayHighs)

    assert_match(/· nothing logged\z/, evidence.rows.first.meta)
    assert_equal "Zero afternoons in this period stayed in range.", evidence.counterweight
  end

  test "days that tie on share come out newest first, the same way every render" do
    seed(days_back(14), flat(120))
    high = flat(120).merge((11 * 60...17 * 60).step(30).to_h { [ it, 260 ] })
    seed([ TODAY - 2, TODAY - 5, TODAY - 9 ], high)

    3.times do
      rows = evidence_of(Insights::Rules::TimeOfDayHighs).rows
      assert_equal [ TODAY - 2, TODAY - 5, TODAY - 9 ], rows.map(&:day)
    end
  end

  test "the highs rule orders its days by how much of the window was above" do
    seed(days_back(14), flat(120))
    # Six afternoons wholly above range, one half of it, one a third.
    seed(days_back(6, from: TODAY - 1), flat(120).merge((11 * 60...17 * 60).step(30).to_h { [ it, 260 ] }))
    seed([ TODAY - 7 ], flat(120).merge((11 * 60...14 * 60).step(30).to_h { [ it, 260 ] }))
    seed([ TODAY - 8 ], flat(120).merge((11 * 60...13 * 60).step(30).to_h { [ it, 260 ] }))

    rows = evidence_of(Insights::Rules::TimeOfDayHighs).rows

    assert_equal 8, rows.length
    assert_equal [ TODAY - 7, TODAY - 8 ], rows.last(2).map(&:day),
                 "the half day, then the third day: worst first"
  end

  # ---- 2. low days ------------------------------------------------------

  test "the lows rule shows every low day, newest first, at its deepest point" do
    seed(days_back(14), flat(120))
    seed([ TODAY - 1, TODAY - 3, TODAY - 5 ], flat(120).merge({ 150 => 55 }))

    candidate = found(Insights::Rules::LowDays)
    evidence = candidate.evidence

    assert_equal "Every low in this period", evidence.lead
    assert_equal [ TODAY - 1, TODAY - 3, TODAY - 5 ], evidence.rows.map(&:day)
    assert_equal "Low at 2:30 am.", evidence.rows.first.note
    assert_equal "down to 3.1 mmol/L", evidence.rows.first.meta
    assert_equal 150, evidence.rows.first.focus_minute
    assert_equal "Eleven nights had nothing under 3.9 mmol/L.", evidence.counterweight,
                 "the noun follows the part the lows fell in (SPEC §9)"
    assert_equal "nights", candidate.window, "the door pre-selects where the lows are"
  end

  test "the lows counterweight is the days with data that had none" do
    seed(days_back(10), flat(120))
    seed([ TODAY - 1, TODAY - 2 ], flat(120).merge({ 150 => 55 }))

    evidence = evidence_of(Insights::Rules::LowDays)

    # Ten days of data, two of them low.
    assert_equal 2, evidence.rows.length
    assert_equal "Eight nights had nothing under 3.9 mmol/L.", evidence.counterweight
  end

  test "no lows at all has nothing to open" do
    seed(days_back(14), flat(120))

    assert_nil evidence_of(Insights::Rules::NoLows)
    assert_not found(Insights::Rules::NoLows).sources?
  end

  # ---- 3. overnight lows ------------------------------------------------

  test "the overnight rule shows one row per night, not one per reading" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ],
         flat(120, every: 5).merge({ 150 => 60, 155 => 55, 160 => 58 }))

    candidate = found(Insights::Rules::OvernightLows)
    evidence = candidate.evidence

    assert_equal "Every overnight low", evidence.lead
    assert_equal 3, evidence.rows.length, "three readings under range is one night"
    assert_equal [ TODAY - 1, TODAY - 2, TODAY - 3 ], evidence.rows.map(&:day)
    assert_equal "Low at 2:35 am.", evidence.rows.first.note
    assert_equal "down to 3.1 mmol/L", evidence.rows.first.meta
    assert_equal "Eleven nights had nothing under 3.9 mmol/L.", evidence.counterweight
    assert_equal "nights", candidate.window
  end

  # ---- 4. toughest weekday ----------------------------------------------

  test "the weekday rule shows every instance of that weekday, newest first" do
    seed(days_back(14), flat(120))
    # Two Fridays that ran low.
    seed([ TODAY, TODAY - 7 ], flat(120).merge((0...600).step(30).to_h { [ it, 55 ] }))

    candidate = found(Insights::Rules::ToughestWeekday)
    evidence = candidate.evidence

    assert_equal "Every Friday in this period", evidence.lead
    assert_equal [ TODAY, TODAY - 7 ], evidence.rows.map(&:day)
    assert_equal "58% in range.", evidence.rows.first.note
    assert_equal "lows recorded", evidence.rows.first.meta
    assert_equal "Your other days averaged 100%.", evidence.counterweight
    assert_equal "friday", candidate.subject
    assert_equal "all", candidate.window
  end

  test "a weekday that ran high rather than low says so" do
    seed(days_back(14), flat(120))
    seed([ TODAY, TODAY - 7 ], flat(120).merge((0...800).step(30).to_h { [ it, 260 ] }))

    rows = evidence_of(Insights::Rules::ToughestWeekday).rows

    assert_equal "mostly above range", rows.first.meta
  end

  test "a weekday with neither reads as neither" do
    seed(days_back(14), flat(120))
    # In range, but a fifth of the day just above the line — not a quarter.
    seed([ TODAY, TODAY - 7 ], flat(120).merge((0...200).step(30).to_h { [ it, 185 ] }))

    rows = evidence_of(Insights::Rules::ToughestWeekday).rows

    assert_equal "no lows, no highs", rows.first.meta
  end

  # ---- 5. period over period --------------------------------------------

  test "the comparison rule shows the six weakest days, lowest first" do
    seed(days_back(28), flat(120))
    # Six days that dropped, by different amounts.
    [ [ 1, 900 ], [ 2, 800 ], [ 3, 700 ], [ 4, 600 ], [ 5, 500 ], [ 6, 400 ], [ 7, 300 ] ]
      .each { |back, until_minute| seed([ TODAY - back ], flat(120).merge((0...until_minute).step(30).to_h { [ it, 260 ] })) }

    previous = Glucose::Aggregate.for_window(Window.new(end_date: TODAY, days: 14, today: TODAY).previous)
    evidence = evidence_of(Insights::Rules::PeriodOverPeriod, previous: previous)

    assert_equal "Weakest days in this period", evidence.lead
    assert_equal 6, evidence.rows.length, "six, of which three show and three sit behind the line"
    assert_equal [ TODAY - 1, TODAY - 2, TODAY - 3, TODAY - 4, TODAY - 5, TODAY - 6 ],
                 evidence.rows.map(&:day)
    assert_equal "38% in range.", evidence.rows.first.note
    assert_equal "time above range", evidence.rows.first.meta
    assert_equal "Nine days were at or above 70%.", evidence.counterweight
  end

  # ---- 6. dawn climb ----------------------------------------------------

  test "the dawn rule shows the mornings that climbed, biggest climb first" do
    climbing = flat(120).merge({ 4 * 60 => 100, 8 * 60 => 200 })
    seed(days_back(10), climbing)
    seed((10...14).map { TODAY - it }, flat(120).merge({ 4 * 60 => 120, 8 * 60 => 120 }))
    # One morning that climbed further than the rest.
    seed([ TODAY - 1 ], flat(120).merge({ 4 * 60 => 90, 8 * 60 => 260 }))

    candidate = found(Insights::Rules::DawnClimb)
    evidence = candidate.evidence

    assert_equal "Mornings that climbed", evidence.lead
    assert_equal TODAY - 1, evidence.rows.first.day
    assert_equal "5.0 at 4 am, 14.4 by 8 am.", evidence.rows.first.note
    assert_equal "up 9.4 mmol/L", evidence.rows.first.meta
    assert_equal 480, evidence.rows.first.focus_minute
    assert_equal "Four mornings did not climb.", evidence.counterweight
    assert_equal "mornings", candidate.window
  end

  test "a morning with no reading near four is not counted either way" do
    seed(days_back(14), flat(120).merge({ 4 * 60 => 100, 8 * 60 => 200 }))
    # A day whose sensor was off until six: no four o'clock reading to climb from.
    GlucoseReading.where(day: TODAY - 1).where("measured_at < ?",
                         (TODAY - 1).in_time_zone("UTC").beginning_of_day + 6.hours).delete_all
    DayStat.recompute(TODAY - 1, user: @user)

    evidence = evidence_of(Insights::Rules::DawnClimb)

    assert_equal 13, evidence.rows.length
    assert_equal "Zero mornings did not climb.", evidence.counterweight
  end

  # ---- 7. rebound highs -------------------------------------------------

  test "the rebound rule shows the lows that turned into highs, with the high marked" do
    seed(days_back(14), flat(120, every: 5))
    rebound = flat(120, every: 5).merge({ 150 => 55, 155 => 120, 210 => 220 })
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ], rebound)

    evidence = evidence_of(Insights::Rules::ReboundHighs)

    assert_equal "Lows that turned into highs", evidence.lead
    assert_equal [ TODAY - 1, TODAY - 2, TODAY - 3 ], evidence.rows.map(&:day)
    assert_equal "Low at 2:30 am, 12.2 mmol/L by 3:30 am.", evidence.rows.first.note
    assert_equal "1 h later", evidence.rows.first.meta
    assert_equal 210, evidence.rows.first.focus_minute, "the dot is on the high, not the low"
    assert_equal "Zero other lows did not turn into a high.", evidence.counterweight
  end

  test "the rebound counterweight counts the lows that stayed down" do
    seed(days_back(14), flat(120, every: 5))
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ],
         flat(120, every: 5).merge({ 150 => 55, 155 => 120, 210 => 220 }))
    seed([ TODAY - 5, TODAY - 6 ], flat(120, every: 5).merge({ 150 => 55, 155 => 120 }))

    evidence = evidence_of(Insights::Rules::ReboundHighs)

    assert_equal 3, evidence.rows.length
    assert_equal "Two other lows did not turn into a high.", evidence.counterweight
  end

  # ---- 8. lows after big boluses ----------------------------------------

  test "the bolus rule pairs each big dose with the low that followed it" do
    doses = days_back(14).index_with { [ { minute: 600, units: 2.0 } ] }
    [ 1, 2, 3 ].each { doses[TODAY - it] = [ { minute: 600, units: 9.0 } ] }
    seed(days_back(14), flat(120, every: 5), treatments: doses)
    # Each big dose is followed by a low an hour and a half later.
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ],
         flat(120, every: 5).merge({ 690 => 60, 695 => 55, 700 => 120 }),
         treatments: doses.slice(TODAY - 1, TODAY - 2, TODAY - 3))

    evidence = evidence_of(Insights::Rules::LowsAfterBigBoluses)

    assert_equal "Big boluses that ended low", evidence.lead
    assert_equal [ TODAY - 1, TODAY - 2, TODAY - 3 ], evidence.rows.map(&:day)
    assert_equal "9 U at 10:00 am, low at 11:35 am.", evidence.rows.first.note
    assert_equal "1 h 35 min later", evidence.rows.first.meta
    assert_equal 695, evidence.rows.first.focus_minute, "the dot is on the low"
    assert_equal "Zero other large boluses did not end low.", evidence.counterweight
  end

  # ---- 9. weekend gap ---------------------------------------------------

  test "the weekend rule shows every weekend day, newest first, naming which it was" do
    seed(days_back(14), flat(120))
    weekend = days_back(14).select { it.saturday? || it.sunday? }
    seed(weekend, flat(120).merge((0...600).step(30).to_h { [ it, 260 ] }))

    evidence = evidence_of(Insights::Rules::WeekendGap)

    assert_equal "Every weekend day in this period", evidence.lead
    assert_equal weekend.sort.reverse, evidence.rows.map(&:day)
    assert_equal "58% in range.", evidence.rows.first.note
    assert_includes [ "Saturday", "Sunday" ], evidence.rows.first.meta
    assert_equal "Weekdays averaged 100%.", evidence.counterweight
  end

  # ---- 10. best stretch -------------------------------------------------

  test "good news gets its receipts too, in order, with no counterweight" do
    seed(days_back(14), flat(120).merge((0...800).step(30).to_h { [ it, 260 ] }))
    run = [ TODAY - 3, TODAY - 2, TODAY - 1, TODAY ]
    seed(run, flat(120))

    evidence = evidence_of(Insights::Rules::BestStretch)

    assert_equal "The run", evidence.lead
    assert_equal run, evidence.rows.map(&:day), "chronological: it is a stretch"
    assert_equal "100% in range.", evidence.rows.first.note
    assert_equal "", evidence.rows.first.meta
    assert_nil evidence.counterweight
  end

  # ---- 11. choppy days --------------------------------------------------

  test "the swings rule shows the days that swung, widest first, with their range" do
    seed(days_back(14), flat(120))
    swings = (0...1440).step(30).each_with_index.to_h { |minute, i| [ minute, i.even? ? 45 : 320 ] }
    seed([ TODAY - 1, TODAY - 2, TODAY - 3 ], swings)

    evidence = evidence_of(Insights::Rules::ChoppyDays)

    assert_equal "Days that swung", evidence.lead
    assert_equal 3, evidence.rows.length
    assert_match(/\AVariability \d+%\.\z/, evidence.rows.first.note)
    assert_equal "2.5–17.8 mmol/L", evidence.rows.first.meta
    assert_equal "Eleven days were steady.", evidence.counterweight
  end

  # ---- 12. sensor gaps --------------------------------------------------

  # The rule is about the numbers themselves, so it only fires when most of the
  # period is thin — which is what these fixtures have to be.
  test "the sensor rule shows the thinnest days first, and how much was covered" do
    seed(days_back(4), flat(120, every: 5))                       # four full days
    seed(days_back(8, from: TODAY - 4), (0...360).step(5).to_h { [ it, 120 ] })  # eight at six hours
    seed([ TODAY - 12 ], (0...240).step(5).to_h { [ it, 120 ] })  # four hours
    seed([ TODAY - 13 ], (0...120).step(5).to_h { [ it, 120 ] })  # two hours

    evidence = evidence_of(Insights::Rules::SensorGaps)

    assert_equal "Days with the sensor off", evidence.lead
    assert_equal 10, evidence.rows.length, "the four full days are not sources"
    assert_equal [ TODAY - 13, TODAY - 12 ], evidence.rows.first(2).map(&:day)
    assert_equal "Sensor off 22 h.", evidence.rows.first.note
    assert_equal "8% covered", evidence.rows.first.meta
    assert_equal "Four days were fully covered.", evidence.counterweight
  end

  test "half an hour off the sensor is not a day with the sensor off" do
    seed(days_back(4), flat(120, every: 5))
    seed(days_back(9, from: TODAY - 4), (0...360).step(5).to_h { [ it, 120 ] })
    # A day at 94% wear: half an hour missing, not a day we could not see.
    seed([ TODAY - 13 ], flat(120, every: 5))
    GlucoseReading.where(day: TODAY - 13).order(:measured_at).last(18).each(&:destroy)
    DayStat.recompute(TODAY - 13, user: @user)

    rows = evidence_of(Insights::Rules::SensorGaps).rows

    assert_equal 9, rows.length
    assert_not_includes rows.map(&:day), TODAY - 13
  end

  # ---- truncation, shared by every rule ---------------------------------

  test "three rows show and the rest sit behind one line" do
    seed(days_back(14), flat(120))
    seed(days_back(9), flat(120).merge({ 150 => 55 }))

    evidence = evidence_of(Insights::Rules::LowDays)

    assert_equal 9, evidence.rows.length
    assert_equal 3, evidence.shown.length
    assert_equal 6, evidence.rest
    assert evidence.more?
  end

  test "four days is one behind the line, and it says so in the singular" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55 }))

    evidence = evidence_of(Insights::Rules::LowDays)

    assert_equal 1, evidence.rest
    assert_equal "1 more day like this.", I18n.t("patterns.sources.more_one")
    assert_equal "See this too", I18n.t("patterns.sources.see_one")
  end

  test "three days or fewer has nothing behind the line" do
    seed(days_back(14), flat(120))
    seed(days_back(3), flat(120).merge({ 150 => 55 }))

    evidence = evidence_of(Insights::Rules::LowDays)

    assert_equal 3, evidence.rows.length
    assert_equal 0, evidence.rest
    assert_not evidence.more?
  end

  # ---- the row's own shape ----------------------------------------------

  test "every row is labelled the way a person reads a date, and links to that day" do
    seed(days_back(14), flat(120))
    seed([ Date.new(2026, 8, 19) ], flat(120).merge({ 150 => 55 }))
    seed([ Date.new(2026, 8, 18) ], flat(120).merge({ 150 => 55 }))

    rows = evidence_of(Insights::Rules::LowDays).rows

    assert_equal [ "Wed 19 Aug", "Tue 18 Aug" ], rows.map(&:label)
    assert_equal Date.new(2026, 8, 19), rows.first.day
  end

  test "evidence is built once, and only for the rules that survive" do
    seed(days_back(14), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55 }))
    candidate = found(Insights::Rules::LowDays)

    assert_same candidate.evidence, candidate.evidence
  end

  test "every rule the engine can return either has days to show or says it has none" do
    seed(days_back(14), flat(120, every: 5).merge({ 150 => 55, 700 => 260 }))

    context = context_for
    Insights::Engine::RULES.each do |klass|
      candidate = klass.new(context).call
      next if candidate.nil?

      evidence = candidate.evidence
      next if evidence.nil?

      assert evidence.rows.any?, "#{klass.key} returned evidence with no rows"
      assert evidence.lead.present?, "#{klass.key} has no lead"
      evidence.rows.each do |row|
        assert row.day.present?, "#{klass.key} has a row with no day"
        assert row.note.present?, "#{klass.key} has a row with no note"
      end
    end
  end
end
