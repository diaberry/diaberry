require "test_helper"

class TimeMachine::MetricTest < ActiveSupport::TestCase
  def metric(key) = TimeMachine::Metric.all.find { it.key == key }

  test "lows keep a decimal and the others are whole" do
    assert_equal "64%", metric("tir").format(63.5)
    assert_equal "1.6%", metric("low").format(1.62)
    assert_equal "0.0%", metric("low").format(0.0)
    assert_equal "38 U", metric("insulin").format(37.7)
    assert_equal "140 g", metric("carbs").format(140.2)
  end

  test "each tab has a label and a key" do
    TimeMachine::Metric.all.each do |metric|
      [ metric.label, metric.more, metric.spoken ].each do |text|
        assert_not_includes text, "translation missing", metric.key
      end
    end
  end

  test "a tab that is unknown or not there answers with In range" do
    tabs = TimeMachine::Metric.all.first(2)

    assert_equal "low", TimeMachine::Metric.pick("low", from: tabs).key
    assert_equal "tir", TimeMachine::Metric.pick("carbs", from: tabs).key
    assert_equal "tir", TimeMachine::Metric.pick("average", from: tabs).key
    assert_equal "tir", TimeMachine::Metric.pick(nil, from: tabs).key
    assert_equal "tir", TimeMachine::Metric.pick([ "low" ], from: tabs).key
  end
end
