require "test_helper"

class Glucose::WearTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)
  FORTNIGHT = (TODAY - 13..TODAY).to_a

  # A row is only what wear reads: the day, the share, and whether it has
  # readings. No database.
  Row = Struct.new(:day, :sensor_pct, :readings_count) do
    def any_readings? = readings_count.positive?
  end

  def rows_for(days, sensor: 100.0) = days.map { Row.new(it, sensor, 288) }

  def wear(rows, dates: FORTNIGHT, today: TODAY, first_day: FORTNIGHT.first)
    Glucose::Wear.new(rows, dates: dates, today: today, first_day: first_day)
  end

  test "three full days in a fortnight are three of the fourteen, not all of them" do
    rows = rows_for(FORTNIGHT.first(3))

    assert_equal 14, wear(rows, today: TODAY + 1).days
    assert_in_delta 300.0 / 14, wear(rows, today: TODAY + 1).pct, 0.001
  end

  test "a day with no row inside the account's history counts as none" do
    rows = rows_for(FORTNIGHT - [ TODAY - 5 ], sensor: 90.0)

    assert_equal 14, wear(rows).days
    assert_in_delta 90.0 * 13 / 14, wear(rows).pct, 0.001
  end

  test "today with no row yet is left out, and today with a row counts" do
    yesterday_back = rows_for(FORTNIGHT - [ TODAY ], sensor: 95.0)

    assert_equal 13, wear(yesterday_back).days
    assert_in_delta 95.0, wear(yesterday_back).pct, 0.001

    with_today = yesterday_back + [ Row.new(TODAY, 50.0, 100) ]
    assert_equal 14, wear(with_today).days
    assert_in_delta (95.0 * 13 + 50.0) / 14, wear(with_today).pct, 0.001
  end

  test "days before the account's first day with readings do not count" do
    # Nine days old: the first five days of the fortnight were before it.
    first = FORTNIGHT[5]
    rows = rows_for(FORTNIGHT.drop(5))

    assert_equal 9, wear(rows, first_day: first).days
    assert_in_delta 100.0, wear(rows, first_day: first).pct, 0.001
  end

  test "a period wholly before the account began counts no days and reads nothing" do
    wear = wear([], first_day: TODAY + 1, today: TODAY + 30)

    assert_equal 0, wear.days
    assert_equal 0.0, wear.pct
  end

  test "days the caller hides are not days of the period" do
    hidden = FORTNIGHT.first(4)
    rows = rows_for(FORTNIGHT - hidden)

    assert_equal 10, wear(rows, dates: FORTNIGHT - hidden).days
    assert_in_delta 100.0, wear(rows, dates: FORTNIGHT - hidden).pct, 0.001
  end

  test "it never reads more than a hundred" do
    assert_equal 100.0, wear(rows_for(FORTNIGHT, sensor: 104.0)).pct
  end

  test "no days at all is nought" do
    assert_equal 0.0, wear([], dates: []).pct
    assert_equal 0, wear([], dates: []).days
  end

  test "a row with readings is proof the account had begun, whatever the database was told" do
    rows = rows_for(FORTNIGHT.drop(10))

    assert_equal 4, wear(rows, first_day: nil).days
    assert_equal 100.0, wear(rows, first_day: nil).pct
  end

  test "left alone it asks the history for the first day" do
    Current.history = Struct.new(:first_day).new(TODAY - 2)

    wear = Glucose::Wear.new(rows_for([ TODAY - 2, TODAY - 1 ]), dates: FORTNIGHT, today: TODAY)

    # The two days since the account began; today has no row yet and is left out.
    assert_equal 2, wear.days
    assert_equal 100.0, wear.pct
  end
end
