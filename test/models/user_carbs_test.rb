require "test_helper"

# The three states of `count_carbs`: derived, pinned on, pinned off (SPEC §4.8).
class UserCarbsTest < ActiveSupport::TestCase
  setup do
    @user = with_user
    travel_to Time.utc(2026, 8, 19, 15, 30)
  end

  teardown { travel_back }

  def stat_on(date, carbs:)
    DayStat.create!(day: date, readings_count: 288, expected_count: 288,
                    avg_mgdl: 140.0, sd_mgdl: 30.0, min_mgdl: 80.0, max_mgdl: 220.0,
                    pct_vlow: 0, pct_low: 0, pct_target: 80, pct_high: 20, pct_vhigh: 0,
                    bolus_units: 20.0, basal_units: 18.0, carbs_g: carbs,
                    sensor_pct: 100.0, range_low_mgdl: 70.0, range_high_mgdl: 180.0)
  end

  test "with nothing stored, the last fortnight decides" do
    assert_nil @user.count_carbs
    refute @user.counts_carbs?, "no carbs recorded means nothing to count"

    stat_on(Current.today - 3, carbs: 145.0)

    assert @user.counts_carbs?
  end

  test "carbs older than the fortnight do not switch it on" do
    stat_on(Current.today - 20, carbs: 210.0)

    refute @user.counts_carbs?
  end

  test "a day right at the edge of the window still counts" do
    stat_on(Current.today - (User::CARBS_LOOKBACK_DAYS - 1), carbs: 60.0)

    assert @user.counts_carbs?
  end

  test "days with no carbs on them are not carbs" do
    stat_on(Current.today - 1, carbs: 0.0)

    refute @user.counts_carbs?
  end

  test "pinned on stays on after the carbs stop" do
    @user.update!(count_carbs: true)

    assert @user.counts_carbs?
    assert @user.carbs_pinned?
    assert @user.counts_carbs?, "nothing in the data, and it still holds"
  end

  test "pinned off stays off after the carbs appear" do
    @user.update!(count_carbs: false)
    stat_on(Current.today - 1, carbs: 180.0)

    refute @user.counts_carbs?, "the app does not change its mind back at you"
    assert @user.carbs_pinned?
  end

  test "the derived answer is not pinned" do
    stat_on(Current.today - 1, carbs: 180.0)

    assert @user.counts_carbs?
    refute @user.carbs_pinned?
  end
end
