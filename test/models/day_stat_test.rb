require "test_helper"

class DayStatTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @midnight = DAY.in_time_zone("UTC").beginning_of_day
  end

  def add_readings(values, interval: 5, from: 0)
    rows = values.each_with_index.map do |value, i|
      minute = from + i * interval
      { measured_at: @midnight + minute.minutes, value_mgdl: value,
        source_uid: "r#{minute}", day: DAY }
    end
    GlucoseReading.import(rows)
  end

  def add_treatment(**attributes)
    Treatment.import([ { day: DAY, source_uid: SecureRandom.hex(6) }.merge(attributes) ])
  end

  test "a day with no readings and no treatments has no row" do
    assert_nil DayStat.recompute(DAY, user: @user)
    assert_equal 0, DayStat.count
  end

  test "percentages and averages come from the readings" do
    add_readings([ 40, 60, 100, 150, 200, 300 ])

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal 6, stat.readings_count
    assert_in_delta 141.667, stat.avg_mgdl, 0.001
    assert_in_delta 16.667, stat.pct_vlow, 0.001
    assert_in_delta 33.333, stat.pct_target, 0.001
    assert_in_delta 16.667, stat.pct_vhigh, 0.001
    assert_equal 40, stat.min_mgdl
    assert_equal 300, stat.max_mgdl
    assert_in_delta 100.0, stat.bucket_percentages.values.sum, 0.0001
  end

  test "the sensor interval is detected from the gaps between readings" do
    add_readings(Array.new(20) { 120 }, interval: 5)
    assert_equal 288, DayStat.recompute(DAY, user: @user).expected_count

    GlucoseReading.delete_all
    add_readings(Array.new(20) { 120 }, interval: 15)
    assert_equal 96, DayStat.recompute(DAY, user: @user).expected_count

    GlucoseReading.delete_all
    add_readings(Array.new(20) { 120 }, interval: 1)
    assert_equal 1440, DayStat.recompute(DAY, user: @user).expected_count
  end

  test "sensor wear is readings against the expected count, capped at a hundred" do
    add_readings(Array.new(144) { 120 }, interval: 5)

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal 288, stat.expected_count
    assert_in_delta 50.0, stat.sensor_pct, 0.001
    assert stat.sensor_partial?
  end

  test "a full day of readings never reports more than a hundred percent wear" do
    add_readings(Array.new(300) { 120 }, interval: 5)

    assert_in_delta 100.0, DayStat.recompute(DAY, user: @user).sensor_pct, 0.001
  end

  test "insulin and carbs are summed by kind" do
    add_readings([ 120 ])
    add_treatment(kind: "bolus", insulin: 6.5, occurred_at: @midnight + 8.hours)
    add_treatment(kind: "smb", insulin: 0.25, occurred_at: @midnight + 9.hours, automatic: true)
    add_treatment(kind: "carbs", carbs: 45.0, occurred_at: @midnight + 8.hours)

    stat = DayStat.recompute(DAY, user: @user)

    assert_in_delta 6.75, stat.bolus_units, 0.0001
    assert_in_delta 45.0, stat.carbs_g, 0.0001
  end

  test "basal units come from the temp basal overlay" do
    add_readings([ 120 ])
    add_treatment(kind: "temp_basal", rate: 1.2, duration_min: 60.0, occurred_at: @midnight)

    stat = DayStat.recompute(DAY, user: @user)

    # no profile exists, so only the covered hour delivers anything
    assert_in_delta 1.2, stat.basal_units, 0.0001
  end

  test "time in automated is null for a day with no automated delivery" do
    add_readings([ 120 ])
    add_treatment(kind: "bolus", insulin: 6.0, occurred_at: @midnight + 8.hours)
    add_treatment(kind: "temp_basal", rate: 0.9, duration_min: 120.0, occurred_at: @midnight, automatic: false)

    assert_nil DayStat.recompute(DAY, user: @user).auto_pct
  end

  test "time in automated is the share of the day under automated basal" do
    add_readings([ 120 ])
    add_treatment(kind: "temp_basal", rate: 0.9, duration_min: 720.0, occurred_at: @midnight, automatic: true)

    assert_in_delta 50.0, DayStat.recompute(DAY, user: @user).auto_pct, 0.1
  end

  test "the range used for the computation is stored alongside it" do
    add_readings([ 120 ])

    stat = DayStat.recompute(DAY, user: @user)

    assert_in_delta 70.0, stat.range_low_mgdl, 0.0001
    assert_in_delta 180.0, stat.range_high_mgdl, 0.0001
    assert_empty DayStat.stale_for(70.0, 180.0)
    assert_equal [ stat ], DayStat.stale_for(90.0, 180.0).to_a
  end

  test "recomputing is idempotent and updates in place" do
    add_readings([ 300, 300 ])
    first = DayStat.recompute(DAY, user: @user)

    add_readings([ 120, 120 ], from: 500)
    second = DayStat.recompute(DAY, user: @user)

    assert_equal first.id, second.id
    assert_equal 1, DayStat.count
    assert_equal 4, second.readings_count
    assert_in_delta 50.0, second.pct_target, 0.001
  end

  test "a day that loses all its rows loses its aggregate" do
    add_readings([ 120 ])
    DayStat.recompute(DAY, user: @user)
    GlucoseReading.delete_all

    assert_nil DayStat.recompute(DAY, user: @user)
    assert_equal 0, DayStat.count
  end

  test "the dominant side decides whether an off-target day reads coral or violet" do
    stat = DayStat.new(pct_vlow: 2.0, pct_low: 10.0, pct_target: 60.0, pct_high: 20.0, pct_vhigh: 8.0)
    assert_equal :high, stat.dominant_side

    stat.pct_low = 30.0
    assert_equal :low, stat.dominant_side
  end

  test "the DST switch days expect exactly the samples they have room for" do
    @user.update!(timezone: "Europe/Oslo")
    fall_back = Date.new(2026, 10, 25)      # 1500 minutes
    spring_forward = Date.new(2026, 3, 29)  # 1380 minutes

    # Both days must be over: a day still running expects only the samples up to
    # now, which on the real 25 October is a different number.
    travel_to Time.utc(2026, 11, 2, 12) do
      [ [ fall_back, 300 ], [ spring_forward, 276 ] ].each do |day, expected|
        midnight = day.in_time_zone("Europe/Oslo").beginning_of_day
        GlucoseReading.import((0...12).map { |i|
          { measured_at: midnight + (i * 5).minutes, value_mgdl: 120,
            source_uid: "dst-#{day}-#{i}", day: day }
        })

        stat = DayStat.recompute(day, user: @user)

        assert_equal expected, stat.expected_count, "#{day} should expect #{expected} five-minute samples"
      end
    end
  end

  # ---- gaps (SPEC §3.7, §8.2.2) ----------------------------------------

  test "gap_minutes is the missing share of the day in minutes" do
    # Twenty hours of a five-minute sensor, then nothing.
    add_readings(Array.new(240) { 120 })

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal 288, stat.expected_count
    assert_equal 240, stat.gap_minutes
    assert_predicate stat, :gap?
  end

  test "a day the sensor covered has no gap" do
    add_readings(Array.new(288) { 120 })

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal 0, stat.gap_minutes
    assert_not stat.gap?
  end

  # The single reads a working sensor loses all day long sum to something that
  # looks like a hole and never was one, which is why the threshold is hours.
  test "a day of scattered missed reads is not a gap" do
    add_readings(Array.new(275) { 120 })

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal 65, stat.gap_minutes
    assert_not stat.gap?
  end

  test "today's gap is measured against the minutes elapsed" do
    travel_to DAY.in_time_zone("UTC").beginning_of_day + 6.hours
    # Three of the six hours so far, at five minutes apart.
    add_readings(Array.new(36) { 120 })

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal 72, stat.expected_count, "six hours, not a whole day"
    assert_equal 180, stat.gap_minutes
  ensure
    travel_back
  end

  # ---- the day vector (SPEC §3.7) --------------------------------------

  test "recompute stores the day vector beside the day's numbers" do
    add_readings(Array.new(12) { 60 }, from: 60)       # 01:00–01:55, below range
    add_readings(Array.new(12) { 250 }, from: 720)     # 12:00–12:55, above range

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal 24, stat.hourly.length
    assert_equal [ 0, nil, nil, 0, 0 ], stat.hourly[0]
    assert_equal [ 12, 60.0, 0.0, 12, 0 ], stat.hourly[1]
    assert_equal [ 12, 250.0, 0.0, 0, 12 ], stat.hourly[12]
  end

  test "the vector is in the user's own hours, not the server's" do
    @user.update!(timezone: "Europe/Oslo")
    # 22:00 UTC on the day before is midnight in Oslo on this day.
    GlucoseReading.import([ { measured_at: DAY.in_time_zone("Europe/Oslo").beginning_of_day,
                              value_mgdl: 120, source_uid: "oslo-0", day: DAY } ])

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal 1, stat.hourly[0][0]
    assert_equal 1, stat.hourly.sum { it[0] }
  end

  test "a day with a treatment and no readings keeps an empty vector" do
    add_treatment(occurred_at: @midnight + 8.hours, kind: "bolus", insulin: 6.0)

    stat = DayStat.recompute(DAY, user: @user)

    assert_equal Array.new(24) { [ 0, nil, nil, 0, 0 ] }, stat.hourly
    # The column is there and says the honest thing: nothing to report.
    assert_nil DayVector.new(stat).tir(0...24)
    assert_in_delta 0.0, DayVector.new(stat).coverage(0...24), 0.001
  end

  test "the vector's time in range is the row's own time in range" do
    add_readings([ 40, 60, 100, 150, 200, 300 ])

    stat = DayStat.recompute(DAY, user: @user)

    assert_in_delta stat.pct_target, DayVector.new(stat).tir(0...24), 1e-9
  end
end
