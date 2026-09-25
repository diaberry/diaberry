require "test_helper"

class TimezoneChangeTest < ActiveSupport::TestCase
  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
  end

  test "moving zones rewrites day buckets and rebuilds the aggregates" do
    # 23:30 UTC is already tomorrow in Oslo (UTC+2 in August); noon is not.
    GlucoseReading.import([
      { measured_at: Time.utc(2026, 8, 18, 23, 30), value_mgdl: 120,
        source_uid: "late", day: Date.new(2026, 8, 18) },
      { measured_at: Time.utc(2026, 8, 18, 12, 0), value_mgdl: 140,
        source_uid: "noon", day: Date.new(2026, 8, 18) }
    ])
    Treatment.import([
      { occurred_at: Time.utc(2026, 8, 18, 23, 0), day: Date.new(2026, 8, 18),
        kind: "bolus", insulin: 4.0, source_uid: "tb" }
    ])
    OnBoardSample.import([
      { sampled_at: Time.utc(2026, 8, 18, 23, 45), day: Date.new(2026, 8, 18),
        iob: -0.4, source_uid: "ds-late" },
      { sampled_at: Time.utc(2026, 8, 18, 12, 0), day: Date.new(2026, 8, 18),
        iob: 2.1, source_uid: "ds-noon" }
    ])
    DayStat.recompute(Date.new(2026, 8, 18), user: @user)
    assert_equal 2, DayStat.find_by!(day: Date.new(2026, 8, 18)).readings_count

    Diaberry::TimezoneChange.new("Europe/Oslo", user: @user, out: StringIO.new).run

    assert_equal "Europe/Oslo", @user.reload.timezone
    assert_equal Date.new(2026, 8, 19), GlucoseReading.find_by!(source_uid: "late").day
    assert_equal Date.new(2026, 8, 18), GlucoseReading.find_by!(source_uid: "noon").day
    assert_equal Date.new(2026, 8, 19), Treatment.find_by!(source_uid: "tb").day
    # The loop's samples are bucketed by the same rule, and move with the rest.
    assert_equal Date.new(2026, 8, 19), OnBoardSample.find_by!(source_uid: "ds-late").day
    assert_equal Date.new(2026, 8, 18), OnBoardSample.find_by!(source_uid: "ds-noon").day

    assert_equal 1, DayStat.find_by!(day: Date.new(2026, 8, 18)).readings_count
    moved = DayStat.find_by!(day: Date.new(2026, 8, 19))
    assert_equal 1, moved.readings_count
    assert_in_delta 4.0, moved.bolus_units, 0.0001
  end

  test "an unknown zone is refused before anything is touched" do
    assert_raises(ArgumentError) do
      Diaberry::TimezoneChange.new("Mars/Olympus_Mons", user: @user, out: StringIO.new).run
    end
    assert_equal "UTC", @user.reload.timezone
  end

  test "the current zone is a no-op" do
    out = StringIO.new
    Diaberry::TimezoneChange.new("UTC", user: @user, out: out).run
    assert_match(/nothing to do/, out.string)
  end

  # A home edit (D18): the current home was never right. A trip is still a
  # trip, and a home before a move is still that home.
  test "a trip keeps its zone and an earlier home stays as it was" do
    readings = (0...(24 * 20)).map do |hour|
      at = Time.utc(2026, 8, 1) + hour.hours
      { measured_at: at, value_mgdl: 120, source_uid: "h#{hour}", day: at.to_date }
    end
    GlucoseReading.import(readings)
    ZonePeriod.homes.sole.update!(zone: "Europe/London", city: "London")
    ZonePeriod.create!(kind: "home", zone: "UTC", city: "UTC", starts_at: Time.utc(2026, 8, 5))
    ZonePeriod.create!(kind: "trip", zone: "Asia/Tokyo", city: "Tokyo",
                       starts_at: Time.utc(2026, 8, 10, 15), ends_at: Time.utc(2026, 8, 13, 23))
    Zones::Refile.new(Time.utc(2026, 8, 1), Time.utc(2026, 8, 21), user: @user).run

    Diaberry::TimezoneChange.new("Europe/Oslo", user: @user, out: StringIO.new).run

    homes = ZonePeriod.homes.to_a.sort_by { it.starts_at || Time.at(0) }
    assert_equal [ "Europe/London", "Europe/Oslo" ], homes.map(&:zone)
    assert_equal "Oslo", homes.last.city
    # 23:30 UTC on the 2nd is still the 3rd in London; on the 7th it is the
    # 8th in Oslo; on the 11th it is Tokyo's 12th.
    assert_equal Date.new(2026, 8, 3), GlucoseReading.find_by!(measured_at: Time.utc(2026, 8, 2, 23)).day
    assert_equal Date.new(2026, 8, 8), GlucoseReading.find_by!(measured_at: Time.utc(2026, 8, 7, 23)).day
    assert_equal Date.new(2026, 8, 12), GlucoseReading.find_by!(measured_at: Time.utc(2026, 8, 11, 15)).day
    assert Zones::Verify.new(user: @user).run.clean?
  end
end
