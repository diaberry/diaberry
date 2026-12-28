require "test_helper"

class TimeMachine::ScaleTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 19)

  def scale(values, least: 20) = TimeMachine::Scale.new(values, least: least)

  def metric(key) = TimeMachine::Metric.all.find { it.key == key }

  def month(number, days:, target:)
    (1..days).each do |day|
      DayStat.create!(day: Date.new(2026, number, day), readings_count: 288, pct_target: target,
                      range_low_mgdl: 70.0, range_high_mgdl: 180.0)
    end
  end

  def scale_of_months
    TimeMachine::Scale.for(TimeMachine::History.new(today: TODAY).months, metric("tir"))
  end

  test "the lowest month is the palest step and the highest the deepest" do
    five = scale([ 40.0, 65.0, 90.0 ])

    assert_equal 1, five.step(40.0)
    assert_equal 1, five.step(49.9)
    assert_equal 2, five.step(50.0)
    assert_equal 3, five.step(65.0)
    assert_equal 5, five.step(90.0)
  end

  test "a value outside the scale stays on its end step" do
    five = scale([ 40.0, 90.0 ])

    assert_equal 1, five.step(2.0)
    assert_equal 5, five.step(100.0)
  end

  test "two near-equal months do not look far apart" do
    near = scale([ 70.0, 72.0 ])

    assert_in_delta 61.0, near.low
    assert_in_delta 81.0, near.high
    assert_equal near.step(70.0), near.step(72.0)
  end

  test "months that are all the same sit in the middle" do
    flat = scale([ 70.0, 70.0 ])

    assert_equal 3, flat.step(70.0)
  end

  test "a scale never starts below nought" do
    low = scale([ 0.5, 1.5 ], least: 5)

    assert_in_delta 0.0, low.low
    assert_in_delta 5.0, low.high
  end

  test "nothing to measure still makes a scale" do
    assert_equal 1, scale([], least: 40).step(0.0)
  end

  test "each tab has its own narrowest span" do
    assert_equal({ "tir" => 20, "low" => 5, "insulin" => 15, "carbs" => 40 },
                 TimeMachine::Metric.all.to_h { [ it.key, it.least ] })
  end

  test "the steps are read off the number before it is rounded" do
    five = scale([ 40.0, 90.0 ])

    assert_equal 1, five.step(49.6)
  end

  test "days reach half the span further at each end" do
    days = scale([ 40.0, 90.0 ]).for_days

    assert_in_delta 15.0, days.low
    assert_in_delta 115.0, days.high
  end

  test "a thin month has no say in the colours" do
    month 5, days: 10, target: 60.0
    month 6, days: 10, target: 90.0
    month 7, days: 3, target: 5.0

    assert_in_delta 60.0, scale_of_months.low
    assert_in_delta 90.0, scale_of_months.high
  end

  test "when every month is thin, they all count" do
    month 6, days: 3, target: 40.0
    month 7, days: 3, target: 80.0

    assert_in_delta 40.0, scale_of_months.low
    assert_in_delta 80.0, scale_of_months.high
  end
end
