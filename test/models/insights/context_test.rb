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
                          low: 70.0, high: 180.0, units: "mmol", timezone: "UTC", **overrides)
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
    assert_equal({ days: 1, part: 0, count: 1 }, context.low_part_tally([ stat ]))
  end

  test "a day with no vector is not a low day, whatever its percentages say" do
    seed(DAY, { 120 => 55, 480 => 120 })
    stat = DayStat.find_by(day: DAY)
    stat.update_column(:hourly, nil)

    assert_empty context.low_day_parts([ stat.reload ])
    assert_equal 0, context.low_part_tally([ stat ])[:days]
  end
end
