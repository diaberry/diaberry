require "test_helper"

# The day vector is the whole reason an experiment can look 180 days back
# without touching the readings table (SPEC §3.7, §11.2), so what it says about
# a window of hours has to be exactly what the readings said.
class DayVectorTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)
  LOW = 70.0
  HIGH = 180.0

  # Readings every five minutes: 60–299 min at 60 mg/dL (48 of them, below
  # range), 12:00–13:55 at 250 (24 of them, above range), everything else 120.
  def shape(skip: [])
    (0...288).filter_map do |i|
      minute = i * 5
      next if skip.any? { it.cover?(minute) }
      value = if minute.between?(60, 299) then 60
      elsif minute.between?(720, 835) then 250
      else 120
      end
      [ minute, value ]
    end
  end

  def hourly(skip: [], timezone: "UTC")
    midnight = DAY.in_time_zone(timezone).beginning_of_day
    readings = shape(skip: skip).map { |minute, value| [ midnight + minute.minutes, value ] }
    DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: timezone)
  end

  def vector(hourly, expected_count: 288)
    DayVector.new(Struct.new(:hourly, :expected_count).new(hourly, expected_count))
  end

  test "each entry is the count, mean, population SD and the two out-of-range counts" do
    rows = hourly

    assert_equal 24, rows.length
    assert_equal [ 12, 120.0, 0.0, 0, 0 ], rows[0]
    assert_equal [ 12, 60.0, 0.0, 12, 0 ], rows[1]
    assert_equal [ 12, 250.0, 0.0, 0, 12 ], rows[12]
  end

  test "an hour with no readings is a row of nothing rather than a row of zeroes" do
    rows = hourly(skip: [ (120..239) ])

    assert_equal [ 0, nil, nil, 0, 0 ], rows[2]
    assert_equal [ 0, nil, nil, 0, 0 ], rows[3]
    assert_equal 24, rows.length
  end

  test "the mean and SD are of the readings the hour actually held" do
    midnight = DAY.in_time_zone("UTC").beginning_of_day
    readings = [ 100, 140, 180 ].each_with_index.map { |v, i| [ midnight + (i * 5).minutes, v ] }

    count, mean, sd, below, above = DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: "UTC").first

    assert_equal 3, count
    assert_in_delta 140.0, mean, 0.001
    assert_in_delta 32.66, sd, 0.01   # population, not sample: √(3200/3)
    assert_equal 0, below
    assert_equal 0, above
  end

  test "time in range over a set of hours is the counts, not an average of averages" do
    v = vector(hourly)

    assert_in_delta 33.333, v.tir(0...6), 0.001    # (72 − 48) / 72
    assert_in_delta 66.666, v.tir(11...17), 0.001  # (72 − 24) / 72
    assert_in_delta 75.0, v.tir(0...24), 0.001     # (288 − 48 − 24) / 288
  end

  test "coverage is what the sensor's own cadence expected of those hours" do
    v = vector(hourly)

    assert_in_delta 100.0, v.coverage(0...6), 0.001
    assert_in_delta 100.0, v.coverage(0...24), 0.001
  end

  test "hours the sensor missed lower the coverage and leave the range exact" do
    v = vector(hourly(skip: [ (120..239) ]))

    assert_in_delta 66.666, v.coverage(0...6), 0.001  # 48 of 72
    assert_in_delta 50.0, v.tir(0...6), 0.001         # (48 − 24) / 48
  end

  test "coverage never reports more than a hundred percent" do
    v = vector(hourly, expected_count: 96)

    assert_in_delta 100.0, v.coverage(0...24), 0.001
  end

  test "the pooled mean and SD are exact against the readings they came from" do
    rows = hourly
    v = vector(rows)
    values = shape.map(&:last)
    stats = Glucose::Stats.new(values, low: LOW, high: HIGH)

    assert_in_delta stats.average_mgdl, v.mean(0...24), 1e-9
    assert_in_delta stats.sd_mgdl, v.sd(0...24), 1e-9
  end

  test "a window that pools an empty hour with a full one ignores the empty one" do
    v = vector(hourly(skip: [ (120..239) ]))

    assert_in_delta 90.0, v.mean(0...6), 1e-9   # 24 × 60 + 24 × 120, over 48
    assert_in_delta 30.0, v.sd(0...6), 1e-9
  end

  test "time in range agrees with Glucose::Stats on any readings" do
    midnight = DAY.in_time_zone("UTC").beginning_of_day

    100.times do |seed|
      rng = Diaberry::SeededRandom.new(seed)
      values = Array.new(288) { (40 + rng.next_float * 280).round }
      readings = values.each_with_index.map { |v, i| [ midnight + (i * 5).minutes, v ] }
      rows = DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: "UTC")

      assert_in_delta Glucose::Stats.new(values, low: LOW, high: HIGH).tir,
                      vector(rows).tir(0...24), 1e-9, "seed #{seed}"
    end
  end

  test "a day whose vector was never computed is a day with no data" do
    v = DayVector.new(Struct.new(:hourly, :expected_count).new(nil, 288))

    assert_not v.present?
    assert_equal 0, v.count(0...24)
    assert_equal 0, v.below(0...24)
    assert_equal 0, v.above(0...24)
    assert_in_delta 0.0, v.coverage(0...24), 0.001
    assert_nil v.tir(0...24)
    assert_nil v.mean(0...24)
    assert_nil v.sd(0...24)
  end

  test "so is a day with no row at all" do
    v = DayVector.new(nil)

    assert_not v.present?
    assert_nil v.tir(0...24)
  end

  test "an hour window the sensor did not reach has no time in range to report" do
    v = vector(hourly(skip: [ (0..1439) ]))

    assert v.present?
    assert_nil v.tir(0...6)
    assert_in_delta 0.0, v.coverage(0...6), 0.001
  end

  test "the two DST days still hold twenty-four hours" do
    [ [ Date.new(2026, 3, 29), 23 ], [ Date.new(2026, 10, 25), 25 ] ].each do |day, real_hours|
      midnight = day.in_time_zone("Europe/Oslo").beginning_of_day
      readings = (0...(real_hours * 12)).map { [ midnight + (it * 5).minutes, 120 ] }

      rows = DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: "Europe/Oslo")

      assert_equal 24, rows.length, "#{day} should still hold 24 entries"
      assert_equal real_hours * 12, rows.sum { it[0] }
    end
  end

  test "the hour that happens twice holds both passes and the one skipped holds none" do
    fall_back = Date.new(2026, 10, 25)
    midnight = fall_back.in_time_zone("Europe/Oslo").beginning_of_day
    readings = (0...300).map { [ midnight + (it * 5).minutes, 120 ] }

    rows = DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: "Europe/Oslo")

    assert_equal 24, rows[2][0], "02:00 runs twice on the fall-back day"

    spring_forward = Date.new(2026, 3, 29)
    midnight = spring_forward.in_time_zone("Europe/Oslo").beginning_of_day
    readings = (0...276).map { [ midnight + (it * 5).minutes, 120 ] }

    rows = DayStat.hourly_from(readings, low: LOW, high: HIGH, timezone: "Europe/Oslo")

    assert_equal [ 0, nil, nil, 0, 0 ], rows[2], "02:00 does not exist on the spring-forward day"
  end
end
