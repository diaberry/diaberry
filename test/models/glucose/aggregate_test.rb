require "test_helper"

class Glucose::AggregateTest < ActiveSupport::TestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
  end

  # Two days built from known readings, so the window numbers can be checked
  # against the same numbers computed over all the readings at once.
  def build_days(sets)
    sets.each_with_index.map do |values, i|
      day = Date.new(2026, 8, 10) + i
      midnight = day.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import(values.each_with_index.map { |value, j|
        { measured_at: midnight + (j * 5).minutes, value_mgdl: value,
          source_uid: "d#{i}-#{j}", day: day }
      })
      DayStat.recompute(day, user: @user)
    end
  end

  test "the pooled numbers match computing over every reading at once" do
    first = [ 90, 110, 130, 150 ]
    second = [ 200, 240, 60, 100, 120 ]
    stats = build_days([ first, second ])

    aggregate = Glucose::Aggregate.new(stats, days: 2)
    direct = Glucose::Stats.new(first + second, low: 70.0, high: 180.0)

    assert_equal 9, aggregate.readings_count
    assert_in_delta direct.average_mgdl, aggregate.average_mgdl, 0.0001
    assert_in_delta direct.sd_mgdl, aggregate.sd_mgdl, 0.0001
    assert_in_delta direct.cv, aggregate.cv, 0.0001
    assert_in_delta direct.gmi, aggregate.gmi, 0.0001
    Glucose::Buckets::KEYS.each do |key|
      assert_in_delta direct.pct(key), aggregate.pct(key), 0.0001, key
    end
  end

  test "percentages are weighted by how many readings each day contributed" do
    stats = build_days([ Array.new(100) { 120 }, Array.new(4) { 300 } ])

    aggregate = Glucose::Aggregate.new(stats, days: 2)

    # 100 in range against 4 very high, not a 50/50 split of the two days
    assert_in_delta 96.15, aggregate.tir, 0.01
    assert_in_delta 3.85, aggregate.pct_vhigh, 0.01
  end

  test "insulin figures are per day across the whole window, not per day with data" do
    stats = build_days([ [ 120 ], [ 120 ] ])
    stats.each { it.update!(bolus_units: 20.0, basal_units: 15.0) }

    # a fortnight where only two days carry data still divides by fourteen
    aggregate = Glucose::Aggregate.new(stats, days: 14)

    assert_in_delta 40.0 / 14, aggregate.bolus_per_day, 0.0001
    assert_in_delta 30.0 / 14, aggregate.basal_per_day, 0.0001
    assert_in_delta 70.0 / 14, aggregate.insulin_per_day, 0.0001
  end

  test "time in automated is hidden when no day in the window knows it" do
    stats = build_days([ [ 120 ], [ 120 ] ])
    stats.each { it.update!(auto_pct: nil) }

    aggregate = Glucose::Aggregate.new(stats, days: 2)

    assert_not aggregate.automated?
    assert_nil aggregate.auto_pct
  end

  test "time in automated averages only the days that know it" do
    stats = build_days([ [ 120 ], [ 120 ] ])
    stats.first.update!(auto_pct: 80.0)
    stats.second.update!(auto_pct: nil)

    aggregate = Glucose::Aggregate.new(stats, days: 2)

    assert aggregate.automated?
    assert_in_delta 80.0, aggregate.auto_pct, 0.0001
  end

  test "an empty window has no numbers rather than zeros pretending to be numbers" do
    aggregate = Glucose::Aggregate.new([], days: 14)

    assert_not aggregate.any?
    assert_nil aggregate.average_mgdl
    assert_nil aggregate.cv
    assert_nil aggregate.gmi
    assert_equal 0.0, aggregate.tir
    assert_equal 0.0, aggregate.sensor_pct
  end

  test "sensor wear without its days is the average over the rows it holds" do
    stats = build_days([ Array.new(288) { 120 }, Array.new(144) { 120 } ])

    assert_in_delta 75.0, Glucose::Aggregate.new(stats, days: 14).sensor_pct, 0.001
  end

  test "sensor wear given its days is over every day that counts" do
    stats = build_days([ Array.new(288) { 120 }, Array.new(144) { 120 } ])
    window = Window.new(start_date: stats.first.day, days: 4, today: stats.first.day + 10)

    aggregate = Glucose::Aggregate.for_window(window, stats: stats)

    # one full day and one half day of the four, not of the two that have a row
    assert_in_delta 37.5, aggregate.sensor_pct, 0.001
    assert aggregate.sensor_partial?
  end

  test "a window built from a first day on is not blamed for the days before it" do
    stats = build_days([ Array.new(288) { 120 }, Array.new(288) { 120 } ])
    window = Window.new(start_date: stats.first.day - 12, days: 14, today: stats.last.day + 5)

    assert_in_delta 100.0, Glucose::Aggregate.for_window(window, stats: stats).sensor_pct, 0.001
  end

  test "goal checks follow the consensus thresholds" do
    stats = build_days([ Array.new(10) { 120 } ])
    aggregate = Glucose::Aggregate.new(stats, days: 1)

    assert aggregate.tir_met?
    assert aggregate.cv_met?

    swingy = Glucose::Aggregate.new(build_days([ [ 40, 300, 60, 280 ] ]), days: 1)
    assert_not swingy.tir_met?
    assert_not swingy.cv_met?
  end
end
