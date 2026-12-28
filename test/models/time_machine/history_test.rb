require "test_helper"

class TimeMachine::HistoryTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 19)

  def row(day, readings: 288, target: 70.0, low: 3.0, vlow: 1.0, bolus: 10.0, basal: 20.0, carbs: 150.0)
    DayStat.create!(day: day, readings_count: readings, pct_target: target, pct_low: low, pct_vlow: vlow,
                    bolus_units: bolus, basal_units: basal, carbs_g: carbs,
                    range_low_mgdl: 70.0, range_high_mgdl: 180.0)
  end

  def history = TimeMachine::History.new(today: TODAY)
  def metric(key) = TimeMachine::Metric.all.find { it.key == key }
  def value(key, stretch) = metric(key).value(stretch.tally)

  def queries
    seen = []
    subscriber = ->(*, payload) { seen << payload[:sql] unless %w[SCHEMA TRANSACTION].include?(payload[:name]) }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") { yield }
    seen
  end

  test "a month's in range and lows are weighted by the readings behind each day" do
    row Date.new(2026, 7, 1), readings: 288, target: 80.0, low: 2.0, vlow: 0.0
    row Date.new(2026, 7, 2), readings: 96, target: 40.0, low: 6.0, vlow: 4.0

    july = history.month(2026, 7)

    assert_in_delta 70.0, value("tir", july), 0.001
    assert_in_delta 4.0, value("low", july), 0.001
  end

  test "a year is the sum of its months, never an average of their averages" do
    row Date.new(2026, 1, 1), target: 90.0
    (1..10).each { row Date.new(2026, 2, it), target: 50.0 }

    assert_in_delta (90.0 + 500.0) / 11, value("tir", history.year(2026)), 0.001
  end

  test "today counts in range and lows, and not in insulin or carbs" do
    row TODAY - 1, target: 80.0, low: 0.0, vlow: 0.0, bolus: 10.0, basal: 20.0, carbs: 200.0
    row TODAY, target: 40.0, low: 8.0, vlow: 0.0, bolus: 2.0, basal: 4.0, carbs: 20.0

    august = history.month(2026, 8)

    assert_in_delta 60.0, value("tir", august), 0.001
    assert_in_delta 4.0, value("low", august), 0.001
    assert_in_delta 30.0, value("insulin", august), 0.001
    assert_in_delta 200.0, value("carbs", august), 0.001
  end

  test "insulin counts only the days a bolus reached us" do
    row Date.new(2026, 7, 1), bolus: 14.0, basal: 20.0
    row Date.new(2026, 7, 2), bolus: 0.0, basal: 18.0

    july = history.month(2026, 7)

    assert_in_delta 34.0, value("insulin", july), 0.001
    assert_equal 1, metric("insulin").days(july.tally)
  end

  test "where no bolus has ever arrived, the basal is what counts" do
    row Date.new(2026, 7, 1), bolus: 0.0, basal: 20.0
    row Date.new(2026, 7, 2), bolus: 0.0, basal: 18.0
    row Date.new(2026, 7, 3), bolus: 0.0, basal: 0.0

    past = history

    assert past.insulin?
    assert_in_delta 19.0, value("insulin", past.month(2026, 7)), 0.001
  end

  test "a bolus that has only arrived today still means doses arrive" do
    row TODAY - 2, bolus: 0.0, basal: 20.0
    row TODAY, bolus: 5.0, basal: 4.0

    assert_not history.insulin?
  end

  test "no insulin anywhere means no Insulin tab" do
    row TODAY - 2, bolus: 0.0, basal: 0.0

    past = history

    assert_not past.insulin?
    assert_equal %w[tir low carbs], TimeMachine::Metric.available(past, carbs: true).map(&:key)
    assert_equal %w[tir low], TimeMachine::Metric.available(past, carbs: false).map(&:key)
  end

  test "a month nobody logged a carb in has no carbs figure, not nought" do
    row Date.new(2026, 6, 1), carbs: 0.0
    row Date.new(2026, 7, 1), carbs: 90.0
    row Date.new(2026, 7, 2), carbs: 0.0

    past = history

    assert_nil value("carbs", past.month(2026, 6))
    assert_equal 0, metric("carbs").days(past.month(2026, 6).tally)
    assert_in_delta 45.0, value("carbs", past.month(2026, 7)), 0.001
  end

  test "a month with no data keeps its place" do
    row Date.new(2026, 5, 10)
    row Date.new(2026, 7, 10)

    past = history

    assert_equal [ 5, 6, 7, 8 ], past.months.map(&:number)
    june = past.month(2026, 6)
    TimeMachine::Metric.all.each do |metric|
      assert_nil metric.value(june.tally), metric.key
      assert_not metric.thin?(june.tally), metric.key
    end
  end

  test "a whole year with nothing in it is still a year" do
    row Date.new(2024, 12, 31)
    row Date.new(2026, 1, 1)

    past = history

    assert_equal [ 2024, 2025, 2026 ], past.years.map(&:number)
    assert_equal 12, past.year(2025).months.length
    assert_nil value("tir", past.year(2025))
  end

  test "fewer than seven counting days is thin" do
    (1..6).each { row Date.new(2026, 6, it) }
    (1..7).each { row Date.new(2026, 7, it) }

    past = history

    assert metric("tir").thin?(past.month(2026, 6).tally)
    assert_not metric("tir").thin?(past.month(2026, 7).tally)
  end

  test "the first month says where the readings began, and this one that it is still going" do
    row Date.new(2026, 6, 6)
    row Date.new(2026, 7, 1)
    row TODAY

    past = history
    june, july, august = past.months

    assert_equal Date.new(2026, 6, 6), past.first_day
    assert june.starts_late?
    assert_equal Date.new(2026, 6, 6), june.from
    assert_not june.current?
    assert_not july.starts_late?
    assert august.current?
  end

  test "history begins with the first readings, whatever was logged before them" do
    row Date.new(2026, 6, 1), readings: 0, carbs: 500.0, bolus: 40.0
    row Date.new(2026, 7, 1), carbs: 100.0, bolus: 10.0
    row Date.new(2026, 7, 2), readings: 0, carbs: 200.0, bolus: 30.0

    past = history
    july = past.month(2026, 7)

    assert_equal Date.new(2026, 7, 1), past.first_day
    assert_equal 7, past.months.first.number
    assert_in_delta 150.0, value("carbs", july), 0.001
    assert_in_delta 40.0, value("insulin", july), 0.001
    assert_in_delta 70.0, value("tir", july), 0.001
    assert_equal 1, metric("tir").days(july.tally)
  end

  test "leap day and the turn of the year land where the calendar puts them" do
    row Date.new(2024, 2, 29), target: 61.0
    row Date.new(2024, 12, 31), target: 62.0
    row Date.new(2025, 1, 1), target: 63.0

    past = history

    assert_in_delta 61.0, value("tir", past.month(2024, 2)), 0.001
    assert_in_delta 62.0, value("tir", past.month(2024, 12)), 0.001
    assert_in_delta 63.0, value("tir", past.month(2025, 1)), 0.001
  end

  test "nothing to look back on until readings began before today" do
    assert history.day_one?
    assert_empty history.months
    assert_empty history.years
    assert_not history.insulin?

    row TODAY
    assert history.day_one?

    row TODAY - 1
    assert_not history.day_one?
  end

  test "a row dated after today is left alone" do
    row TODAY - 1, target: 70.0
    row TODAY + 1, target: 10.0

    assert_in_delta 70.0, value("tir", history.month(2026, 8)), 0.001
  end

  test "a month's days: outside history is nil, a day with no row is empty, today is in" do
    row TODAY - 3, target: 90.0
    row TODAY, bolus: 2.0, basal: 4.0, carbs: 20.0

    past = history
    days = past.days(past.month(2026, 8)).to_h

    assert_equal 31, days.length
    assert_nil days[TODAY - 4]
    assert_nil days[TODAY + 1]
    assert_in_delta 90.0, metric("tir").value(days[TODAY - 3]), 0.001
    assert_nil metric("tir").value(days[TODAY - 2])
    assert_in_delta 6.0, metric("insulin").value(days[TODAY]), 0.001
    assert_in_delta 20.0, metric("carbs").value(days[TODAY]), 0.001
  end

  test "all of history is one query of sums, and no day is ever loaded" do
    (0..800).step(3) { row TODAY - it }
    loaded = 0
    counter = ->(*, payload) { loaded += payload[:record_count] }

    seen = ActiveSupport::Notifications.subscribed(counter, "instantiation.active_record") do
      queries do
        past = history
        past.years.each(&:tally)
        past.first_day
        past.insulin?
      end
    end

    assert_equal 1, seen.length, seen.join("\n")
    assert_match(/GROUP BY/, seen.first)
    assert_no_match(/hourly|glucose_readings|treatments/, seen.first)
    assert_equal 0, loaded
  end
end
