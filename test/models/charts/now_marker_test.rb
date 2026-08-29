require "test_helper"

# Where today stops (SPEC §8.3).
class Charts::NowMarkerTest < ActiveSupport::TestCase
  setup do
    @user = create_user(timezone: "Europe/Oslo")
    Current.user = @user
  end

  test "today's cut is the current local minute" do
    # 14:30 UTC is 16:30 in Oslo, which is 990 minutes past local midnight.
    travel_to Time.utc(2026, 8, 21, 14, 30)

    marker = Charts::NowMarker.new(Date.new(2026, 8, 21))

    assert_predicate marker, :today?
    assert_equal 990, marker.cut_minute
    assert_in_delta Charts::DayGeometry.x(990), marker.x, 0.001
  ensure
    travel_back
  end

  test "a past day has no cut" do
    travel_to Time.utc(2026, 8, 21, 14, 30)

    marker = Charts::NowMarker.new(Date.new(2026, 8, 20))

    assert_not marker.today?
    assert_nil marker.cut_minute
    assert_nil marker.x
  ensure
    travel_back
  end
end
