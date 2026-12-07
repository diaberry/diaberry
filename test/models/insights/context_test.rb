require "test_helper"

class Insights::ContextTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18) # a Tuesday

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @window = Window.new(start_date: DAY - 13, days: 14, today: DAY)
  end

  def context(**overrides)
    Insights::Context.new(window: @window, dates: @window.to_a,
                          stats: DayStat.between(@window.start_date, @window.end_date).to_a,
                          low: 70.0, high: 180.0, units: "mmol", zones: "UTC", **overrides)
  end

  def seed(day, minute_values)
    midnight = day.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import(minute_values.map { |minute, value|
      { measured_at: midnight + minute.minutes, value_mgdl: value,
        source_uid: "c-#{day}-#{minute}", day: day }
    })
    DayStat.recompute(day, user: @user)
  end

  test "readings localize the minute and classify lows and highs" do
    seed(DAY, { 90 => 60, 480 => 120, 900 => 220 })

    ctx = context
    assert_equal [ 90, 480, 900 ], ctx.readings.map { it[:minute] }
    assert_equal [ 60 ], ctx.lows.map { it[:value] }
    assert_equal [ 220 ], ctx.highs.map { it[:value] }
    assert_equal [ DAY ], ctx.low_days
  end

  test "preloaded readings are used verbatim, with no second query" do
    handed_over = [ { at: Time.utc(2026, 8, 18, 8), minute: 480, day: DAY, value: 65 } ]

    ctx = context(readings: handed_over)

    assert_same handed_over, ctx.readings
    assert_equal 1, ctx.lows.length
  end

  test "the four day parts count excursions inside their own hours" do
    # A high at 14:00 belongs to the afternoon (11–17), nowhere else.
    seed(DAY, { 14 * 60 => 250, 20 * 60 => 120 })

    parts = context.day_window_stats
    afternoon = parts.find { it[:name] == "in the afternoon" }
    evening = parts.find { it[:name] == "in the evening" }

    assert_equal 100, afternoon[:above]
    assert_equal 0, evening[:above]
    assert_equal 0, parts.find { it[:name] == "overnight" }[:count]
  end

  test "weekday stats skip weekdays with no data" do
    seed(DAY, { 480 => 120 }) # Tuesday only

    stats = context.weekday_stats
    assert_equal [ 1 ], stats.map { it[:index] } # Monday-first index: Tuesday = 1
    assert_in_delta 100.0, stats.first[:tir], 0.01
  end

  test "boluses include SMBs — the same insulin story day_stats tells" do
    midnight = DAY.in_time_zone("UTC").beginning_of_day
    Treatment.import([
      { occurred_at: midnight + 8.hours, day: DAY, kind: "bolus", insulin: 4.0, source_uid: "b1" },
      { occurred_at: midnight + 9.hours, day: DAY, kind: "smb", insulin: 0.4, source_uid: "s1" },
      { occurred_at: midnight + 10.hours, day: DAY, kind: "carbs", carbs: 20.0, source_uid: "c1" }
    ])

    assert_equal [ 4.0, 0.4 ], context.boluses.map { it[:units] }
  end

  test "one treatments query serves every kind, and boluses filter it" do
    midnight = DAY.in_time_zone("UTC").beginning_of_day
    Treatment.import([
      { occurred_at: midnight + 8.hours, day: DAY, kind: "bolus", insulin: 4.0, carbs: 45.0,
        source_uid: "b1" },
      { occurred_at: midnight + 9.hours, day: DAY, kind: "carbs", carbs: 20.0, source_uid: "c1" },
      { occurred_at: midnight + 10.hours, day: DAY, kind: "temp_basal", rate: 0.0,
        duration_min: 45.0, source_uid: "t1" }
    ])
    ctx = context

    queries = 0
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries += 1 if payload[:sql].to_s.include?('FROM "treatments"')
    end
    3.times { ctx.treatments }
    ctx.boluses
    ctx.carb_entries
    ActiveSupport::Notifications.unsubscribe(subscription)

    assert_equal 1, queries, "one load for the period, filtered in Ruby from there"
    assert_equal 3, ctx.treatments.length
    assert_equal [ 4.0 ], ctx.boluses.map { it[:units] }
    assert_equal [ 45.0, 20.0 ], ctx.carb_entries.map { it[:carbs] }
    assert_equal [ 480, 540, 600 ], ctx.treatments.map { it[:minute] }
  end

  test "readings are grouped by day in the order they were read" do
    seed(DAY - 1, { 60 => 120, 600 => 130 })
    seed(DAY, { 90 => 110 })

    grouped = context.readings_by_day

    assert_equal [ DAY - 1, DAY ], grouped.keys
    assert_equal [ 60, 600 ], grouped[DAY - 1].map { it[:minute] }
  end

  # ---- low episodes (SPEC §9) -------------------------------------------

  test "a run of low readings is one episode, at its deepest point" do
    seed(DAY, { 0 => 120, 120 => 65, 125 => 55, 130 => 58, 135 => 120 })

    episodes = context.low_episodes

    assert_equal 1, episodes.length
    assert_equal 125, episodes.first.minute
    assert_equal 55, episodes.first.value
    assert_equal DAY, episodes.first.day
    assert_equal 0, episodes.first.part, "half past two in the morning is the night"
  end

  test "two lows half an hour apart are the same episode still going" do
    seed(DAY, { 120 => 60, 145 => 120, 150 => 62, 400 => 120 })

    assert_equal 1, context.low_episodes.length
  end

  test "thirty-one minutes apart makes them two" do
    seed(DAY, { 120 => 60, 151 => 62, 400 => 120 })

    episodes = context.low_episodes

    assert_equal 2, episodes.length
    assert_equal [ 120, 151 ], episodes.map(&:minute)
  end

  test "an episode across midnight is one episode, not one a side" do
    seed(DAY - 1, { 1430 => 60, 1435 => 58 })
    seed(DAY, { 0 => 55, 5 => 120 })

    episodes = context.low_episodes

    assert_equal 1, episodes.length
    assert_equal DAY, episodes.first.day, "the day is where it bottomed out"
    assert_equal 55, episodes.first.value
  end

  test "the nadir ties to the earlier reading" do
    seed(DAY, { 120 => 55, 125 => 55, 130 => 120 })

    assert_equal 120, context.low_episodes.first.minute
  end

  test "an episode knows when it came back up, and when it did not" do
    seed(DAY, { 120 => 60, 125 => 120 })
    seed(DAY - 1, { 120 => 60 })

    recovered, stranded = context.low_episodes.partition { it.day == DAY }

    assert_equal DAY.in_time_zone("UTC").beginning_of_day + 125.minutes,
                 recovered.first.recovery_at
    assert_nil stranded.first.recovery_at, "nothing above range within three hours"
  end

  test "an episode knows whether it turned into a high, and which reading did it" do
    seed(DAY, { 120 => 60, 125 => 120, 180 => 220, 400 => 120 })

    episode = context.low_episodes.first

    assert episode.rebounded
    assert_equal 220, episode.rebound_value
    assert_equal DAY.in_time_zone("UTC").beginning_of_day + 180.minutes, episode.rebound_at
  end

  test "a high more than two hours after the low is not a rebound" do
    seed(DAY, { 120 => 60, 125 => 120, 300 => 220 })

    episode = context.low_episodes.first

    assert_not episode.rebounded
    assert_nil episode.rebound_at
  end

  # ---- the low part tally, shared with the card (SPEC §8.4.1) -----------

  test "a low day's part is where most of its below-range readings fell" do
    seed(DAY, (0...1440).step(5).to_h { [ it, 120 ] })
    stat = DayStat.find_by(day: DAY)
    hourly = stat.hourly.dup
    hourly[3] = [ 12, 60.0, 0.0, 12, 0 ]
    hourly[20] = [ 12, 60.0, 0.0, 4, 0 ]
    stat.update!(hourly: hourly)

    assert_equal [ 0 ], context.low_day_parts([ stat.reload ])
    assert_equal({ days: 1, part: 0, count: 1, named: true }, context.low_part_tally([ stat ]))
  end

  # A part is named only when more than half of the low days are in it. One low
  # day in two is half, and a 2–2 split is half twice: in both the tie-break
  # picks the earlier part, and the sentence "one of your two low days was
  # between 11 and 12" would be as true of the other one.
  test "a part is named only when more than half of the low days are in it" do
    seed(DAY, { 11 * 60 + 49 => 60 })
    seed(DAY - 1, { 23 * 60 + 14 => 60 })
    seed(DAY - 2, { 3 * 60 => 60 })
    seed(DAY - 3, { 20 * 60 => 60 })
    stats = ->(*days) { days.map { DayStat.find_by(day: it) } }

    one_in_two = context.low_part_tally(stats.(DAY, DAY - 1))
    assert_equal({ days: 2, part: 2, count: 1, named: false }, one_in_two,
                 "the tie-break still lands somewhere, but nothing is named")

    two_in_two = context.low_part_tally(stats.(DAY - 1, DAY - 3))
    assert_equal({ days: 2, part: 3, count: 2, named: true }, two_in_two)

    two_in_three = context.low_part_tally(stats.(DAY - 1, DAY - 3, DAY))
    assert_equal({ days: 3, part: 3, count: 2, named: true }, two_in_three)

    two_of_four = context.low_part_tally(stats.(DAY - 1, DAY - 3, DAY, DAY - 2))
    assert_equal({ days: 4, part: 3, count: 2, named: false }, two_of_four,
                 "two of four, with the rest in two other parts, is half and not more")
  end

  test "a tie between two parts names neither" do
    seed(DAY, { 11 * 60 + 49 => 60 })
    seed(DAY - 1, { 14 * 60 => 60 })
    seed(DAY - 2, { 23 * 60 + 14 => 60 })
    seed(DAY - 3, { 20 * 60 => 60 })
    tally = context.low_part_tally([ DAY, DAY - 1, DAY - 2, DAY - 3 ].map { DayStat.find_by(day: it) })

    assert_equal({ days: 4, part: 2, count: 2, named: false }, tally)
  end

  test "a day with no vector is not a low day, whatever its percentages say" do
    seed(DAY, { 120 => 55, 480 => 120 })
    stat = DayStat.find_by(day: DAY)
    stat.update_column(:hourly, nil)

    assert_empty context.low_day_parts([ stat.reload ])
    assert_equal 0, context.low_part_tally([ stat ])[:days]
  end

  # ---- what happened around a moment (SPEC §9) --------------------------

  def one_unit_an_hour
    BasalProfile.create!(starts_at: (DAY - 30).in_time_zone("UTC").beginning_of_day,
                         source_uid: "p-#{DAY}",
                         schedule: [ { "minutes" => 0, "rate" => 1.0 } ])
  end

  def treat(minute, **attributes)
    Treatment.import([ { occurred_at: DAY.in_time_zone("UTC").beginning_of_day + minute.minutes,
                         day: DAY, source_uid: "t-#{minute}-#{attributes.hash}" }
                         .merge(attributes) ])
  end

  test "a meal is a carb entry big enough to move anything" do
    treat(480, kind: "bolus", insulin: 4.0, carbs: 45.0)
    treat(600, kind: "carbs", carbs: 12.0)
    treat(700, kind: "carbs", carbs: 20.0)

    ctx = context

    assert_equal [ 45.0, 12.0, 20.0 ], ctx.carb_entries.map { it[:carbs] }
    assert_equal [ 45.0, 20.0 ], ctx.meals.map { it[:carbs] }, "twenty grams is the floor"
  end

  test "the meal's bolus is the first real dose around the food, and never an SMB" do
    treat(480, kind: "smb", insulin: 0.4)
    treat(465, kind: "bolus", insulin: 5.0)
    treat(480, kind: "bolus", insulin: 6.0, carbs: 50.0)
    ctx = context
    meal = ctx.meals.sole

    assert_equal 5.0, ctx.meal_bolus(meal)[:units], "the one fifteen minutes before it"
    assert_equal 15, ctx.prebolus_minutes(meal)
  end

  test "a bolus an hour and a minute early is not the meal's bolus" do
    treat(419, kind: "bolus", insulin: 5.0)
    treat(480, kind: "carbs", carbs: 50.0)

    ctx = context
    assert_nil ctx.meal_bolus(ctx.meals.sole)
    assert_nil ctx.prebolus_minutes(ctx.meals.sole)
  end

  test "an hour early exactly still counts, and so does a quarter of an hour late" do
    treat(420, kind: "bolus", insulin: 5.0)
    treat(480, kind: "carbs", carbs: 50.0)
    assert_equal 60, context.prebolus_minutes(context.meals.sole)

    Treatment.delete_all
    treat(495, kind: "bolus", insulin: 5.0)
    treat(480, kind: "carbs", carbs: 50.0)
    assert_equal(-15, context.prebolus_minutes(context.meals.sole))
  end

  test "a dose under half a unit is not the meal's bolus either" do
    treat(470, kind: "bolus", insulin: 0.4)
    treat(480, kind: "carbs", carbs: 50.0)

    assert_nil context.meal_bolus(context.meals.sole)
  end

  test "carbs near a moment are half an hour either side" do
    treat(450, kind: "carbs", carbs: 20.0)
    treat(480, kind: "carbs", carbs: 30.0)
    treat(511, kind: "carbs", carbs: 40.0)
    midnight = DAY.in_time_zone("UTC").beginning_of_day

    ctx = context
    assert_in_delta 50.0, ctx.carbs_near(midnight + 480.minutes), 0.001
    assert_in_delta 0.0, ctx.carbs_near(midnight + 700.minutes), 0.001
  end

  test "a bolus with grams around it covered a meal; one without corrected something" do
    treat(480, kind: "bolus", insulin: 6.0)
    treat(490, kind: "carbs", carbs: 50.0)
    treat(900, kind: "bolus", insulin: 2.0)

    ctx = context
    meal, correction = ctx.boluses

    assert_equal "meal", ctx.bolus_class(meal)
    assert_equal "correction", ctx.bolus_class(correction)
  end

  test "the three meal slots are by the clock, and nothing else is a slot" do
    ctx = context

    assert_equal :breakfast, ctx.slot_of(5 * 60)
    assert_equal :breakfast, ctx.slot_of(9 * 60 + 59)
    assert_nil ctx.slot_of(10 * 60)
    assert_equal :lunch, ctx.slot_of(12 * 60)
    assert_nil ctx.slot_of(14 * 60)
    assert_equal :dinner, ctx.slot_of(19 * 60)
    assert_nil ctx.slot_of(21 * 60)
    assert_nil ctx.slot_of(3 * 60)
  end

  test "a meal's rise is its peak against where it started" do
    seed(DAY, { 465 => 120, 480 => 130, 540 => 200, 600 => 160 })
    treat(480, kind: "carbs", carbs: 50.0)

    ctx = context
    assert_in_delta 75.0, ctx.meal_rise(ctx.meals.sole), 0.001
  end

  test "a meal with nothing measured either side has no rise" do
    seed(DAY, { 900 => 120 })
    treat(480, kind: "carbs", carbs: 50.0)

    assert_nil context.meal_rise(context.meals.sole)
  end

  test "exercise is named by its label, or by the one fixed reason AndroidAPS sends" do
    treat(600, kind: "temp_target", label: "Gym")
    treat(700, kind: "temp_target", label: "Activity")
    treat(800, kind: "override", label: "Long run")
    treat(900, kind: "temp_target", label: "Sleep")
    treat(1000, kind: "bolus", insulin: 4.0, label: "Walk")

    labels = context.exercise_adjustments.map { it[:label] }

    assert_equal [ "Gym", "Activity", "Long run" ], labels
    assert_not_includes labels, "Sleep", "a preset called Sleep is not exercise"
    assert_not_includes labels, "Walk", "and a bolus is not an adjustment"
  end

  test "adjustments are the three kinds and nothing else" do
    treat(600, kind: "temp_target", label: "Gym")
    treat(700, kind: "override", label: "x")
    treat(800, kind: "profile_switch", label: "y")
    treat(900, kind: "bolus", insulin: 4.0)

    assert_equal %w[temp_target override profile_switch], context.adjustments.map { it[:kind] }
  end

  # ---- overnight insulin ------------------------------------------------

  test "overnight insulin is the basal before six plus the boluses before six" do
    one_unit_an_hour
    treat(120, kind: "bolus", insulin: 2.0)
    treat(700, kind: "bolus", insulin: 5.0)

    # Six hours at one unit an hour, plus the one dose inside the window.
    assert_in_delta 8.0, context.overnight_insulin(DAY), 0.01
  end

  test "an SMB in the night counts: it is insulin the person did not ask for" do
    one_unit_an_hour
    treat(180, kind: "smb", insulin: 0.6)

    assert_in_delta 6.6, context.overnight_insulin(DAY), 0.01
  end

  test "a zero temp basal in the night takes the basal with it" do
    one_unit_an_hour
    treat(0, kind: "temp_basal", rate: 0.0, duration_min: 180.0, automatic: true)

    assert_in_delta 3.0, context.overnight_insulin(DAY), 0.01
  end

  test "with no profile at all there is no basal to count" do
    treat(120, kind: "bolus", insulin: 2.0)

    assert_in_delta 2.0, context.overnight_insulin(DAY), 0.01
  end

  test "profiles are read once for the period, not once a day" do
    one_unit_an_hour
    ctx = context

    queries = 0
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries += 1 if payload[:sql].to_s.include?('FROM "basal_profiles"')
    end
    @window.to_a.each { ctx.overnight_insulin(it) }
    ActiveSupport::Notifications.unsubscribe(subscription)

    assert_equal 1, queries
  end
end
