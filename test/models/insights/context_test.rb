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
end
