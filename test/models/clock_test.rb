require "test_helper"

# Characterization: the new formatter against every copy it replaces, before
# any caller moves over. Temporary — once the callers read `Clock`, the old
# copies go and the literal tables below are what stays.
class ClockCharacterizationTest < ActiveSupport::TestCase
  test "time matches both old clocks for every minute of the day" do
    (0..1440).each do |m|
      assert_equal Charts::DayGeometry.clock(m), Clock.time(m, format: "12h"), "minute #{m}"
      assert_equal Insights::Words.clock(m), Clock.time(m, format: "12h"), "minute #{m}"
    end
  end

  test "hour matches both old hours for every hour, 24 included" do
    context = Insights::Context.allocate
    (0..24).each do |h|
      assert_equal Insights::Words.hour(h), Clock.hour(h, format: "12h"), "hour #{h}"
      assert_equal context.clock_hour(h), Clock.hour(h, format: "12h"), "hour #{h}"
    end
  end

  test "span matches the adjustment lane's, ends past midnight included" do
    lane = Charts::AdjustmentLane.allocate
    (0..1440).step(10).each do |from|
      (0..2880).step(10).each do |to|
        assert_equal lane.send(:span, from, to), Clock.span(from, to, format: "12h"), "#{from}..#{to}"
      end
    end
  end

  test "hour_pair matches the low-days title for every pair of hours" do
    rule = Insights::Rules::LowDays.allocate
    (0..24).each do |from|
      (0..24).each do |to|
        expected = [ rule.send(:from_hour, from, to), Insights::Words.hour(to) ]
        assert_equal expected, Clock.hour_pair(from, to, format: "12h"), "#{from}..#{to}"
      end
    end
  end

  test "hour labels match the chart's" do
    assert_equal Charts::DayGeometry::HOUR_LABELS, Clock.hour_labels(format: "12h")
  end

  test "24h matches what the loop light and the updater print today" do
    [ 0, 5, 455, 842, 1439 ].each do |m|
      at = Time.utc(2026, 9, 22) + m.minutes
      assert_equal at.strftime("%H:%M"), Clock.time(m, format: "24h")
    end
  end
end
