require "test_helper"

class Glucose::StatsTest < ActiveSupport::TestCase
  test "average and population standard deviation against hand-computed values" do
    stats = Glucose::Stats.new([ 100, 120, 140, 160 ], low: 70.0, high: 180.0)

    assert_equal 4, stats.count
    assert_in_delta 130.0, stats.average_mgdl, 0.0001
    # population sd of 100,120,140,160 is sqrt(500) = 22.3607
    assert_in_delta 22.3607, stats.sd_mgdl, 0.0001
    assert_in_delta 17.2005, stats.cv, 0.001
  end

  test "GMI follows the consensus formula" do
    stats = Glucose::Stats.new([ 154 ], low: 70.0, high: 180.0)

    # 3.31 + 0.02392 * 154 = 6.99368
    assert_in_delta 6.9937, stats.gmi, 0.0001
  end

  test "bucket percentages add up to a hundred" do
    values = [ 40, 60, 100, 150, 200, 300 ]
    stats = Glucose::Stats.new(values, low: 70.0, high: 180.0)

    assert_in_delta 16.667, stats.pct(:vlow), 0.001
    assert_in_delta 16.667, stats.pct(:low), 0.001
    assert_in_delta 33.333, stats.pct(:target), 0.001
    assert_in_delta 16.667, stats.pct(:high), 0.001
    assert_in_delta 16.667, stats.pct(:vhigh), 0.001
    assert_in_delta 100.0, Glucose::Buckets::KEYS.sum { stats.pct(it) }, 0.0001
    assert_in_delta 33.333, stats.pct_low, 0.001
    assert_in_delta 33.333, stats.pct_high, 0.001
  end

  test "an empty set has no average and no percentages" do
    stats = Glucose::Stats.new([], low: 70.0, high: 180.0)

    assert_not stats.any?
    assert_nil stats.average_mgdl
    assert_nil stats.cv
    assert_nil stats.gmi
    assert_equal 0.0, stats.pct(:target)
  end

  test "min and max come straight from the values" do
    stats = Glucose::Stats.new([ 88, 42, 310 ], low: 70.0, high: 180.0)

    assert_equal 42, stats.min_mgdl
    assert_equal 310, stats.max_mgdl
  end

  test "quantiles interpolate linearly" do
    sorted = [ 10, 20, 30, 40 ]

    assert_equal 10, Glucose::Stats.quantile(sorted, 0)
    assert_equal 40, Glucose::Stats.quantile(sorted, 1)
    assert_in_delta 25.0, Glucose::Stats.quantile(sorted, 0.5), 0.0001
    assert_in_delta 17.5, Glucose::Stats.quantile(sorted, 0.25), 0.0001
    assert_in_delta 32.5, Glucose::Stats.quantile(sorted, 0.75), 0.0001
  end

  test "a quantile of nothing is zero rather than an error" do
    assert_equal 0.0, Glucose::Stats.quantile([], 0.5)
  end
end
