require "test_helper"

class Zones::RefileTest < ActiveSupport::TestCase
  # Santiago goes back from 24:00 to 23:00 at 03:00 UTC on 5 April 2026. The
  # rule before the timeline filed that repeated hour under the 4th; the clock
  # had reached the 5th, so it belongs there (SPEC §4.4).
  test "the migration's pass moves a midnight clock change's repeated hour to the new date" do
    user = with_user(timezone: "America/Santiago")
    zone = ActiveSupport::TimeZone["America/Santiago"]
    readings = (0...(6 * 12)).map do |i|
      at = Time.utc(2026, 4, 5, 0) + (i * 5).minutes
      { measured_at: at, value_mgdl: 120, source_uid: "r#{i}", day: at.in_time_zone(zone).to_date }
    end
    GlucoseReading.import(readings)
    [ Date.new(2026, 4, 4), Date.new(2026, 4, 5) ].each { DayStat.recompute(it, user: user) }
    assert_equal 48, DayStat.find_by!(day: Date.new(2026, 4, 4)).readings_count

    days = Zones::Refile.held_stretches!(user: user)

    assert_includes days, Date.new(2026, 4, 4)
    assert_equal Date.new(2026, 4, 5), GlucoseReading.find_by!(source_uid: "r36").day, "03:00 UTC, the first repeated 23:00"
    assert_equal Date.new(2026, 4, 4), GlucoseReading.find_by!(source_uid: "r35").day, "02:55 UTC, 23:55 the first time"
    assert_equal 36, DayStat.find_by!(day: Date.new(2026, 4, 4)).readings_count
    assert_equal 36, DayStat.find_by!(day: Date.new(2026, 4, 5)).readings_count
    assert Zones::Verify.new(user: user).run.clean?
  end

  test "a zone whose clocks go back in the small hours has nothing to re-file" do
    user = with_user
    GlucoseReading.import([ { measured_at: Time.utc(2026, 10, 25, 1), value_mgdl: 120,
                              source_uid: "r", day: Date.new(2026, 10, 25) } ])

    assert_no_queries_match(/glucose_readings|treatments|on_board_samples/) do
      assert_empty Zones::Refile.held_stretches!(user: user)
    end
  end

  test "a trip re-files its days, and removing it files them back" do
    user = with_user
    oslo = ActiveSupport::TimeZone["Europe/Oslo"]
    GlucoseReading.import((0...(24 * 4)).map do |i|
      at = Time.utc(2026, 8, 11, 0) + i.hours
      { measured_at: at, value_mgdl: 100 + i, source_uid: "h#{i}", day: at.in_time_zone(oslo).to_date }
    end)
    (Date.new(2026, 8, 11)..Date.new(2026, 8, 15)).each { DayStat.recompute(it, user: user) }
    before = GlucoseReading.order(:source_uid).pluck(:source_uid, :day)

    trip = ZonePeriod.create!(kind: "trip", zone: "Asia/Tokyo", city: "Tokyo",
                              starts_at: Time.utc(2026, 8, 12, 3), ends_at: Time.utc(2026, 8, 13, 22))
    Zones::Refile.new(trip.starts_at, trip.ends_at, user: user).run

    # 15:00 UTC on the 12th is midnight into the 13th in Tokyo.
    assert_equal Date.new(2026, 8, 13), GlucoseReading.find_by!(measured_at: Time.utc(2026, 8, 12, 15)).day
    assert Zones::Verify.new(user: user).run.clean?

    trip.destroy!
    Zones::Refile.new(trip.starts_at, trip.ends_at, user: user).run
    assert_equal before, GlucoseReading.order(:source_uid).pluck(:source_uid, :day)
    assert Zones::Verify.new(user: user).run.clean?
  end

  # A re-file that outlives an erase has nothing to file (SPEC §6.5). The
  # readings here are ones a writer landed after the account was gone, and the
  # test is that the stretch does not touch them or rebuild a day for them.
  test "a stretch whose account was erased under it moves nothing and rebuilds nothing" do
    user = with_user(timezone: "Europe/Oslo")
    zones = Zones::Timeline.for(user)
    Account.erase!
    at = Time.utc(2026, 8, 12, 23, 30)
    GlucoseReading.import([ { measured_at: at, value_mgdl: 120, source_uid: "late", day: at.to_date } ])
    assert_not_equal zones.day_of(at), at.to_date, "the row has to need moving for this to prove anything"

    days = Zones::Refile.new(at - 1.hour, at + 1.hour, user: user, zones: zones).run

    assert_empty days
    assert_equal at.to_date, GlucoseReading.find_by!(source_uid: "late").day
    assert_equal 0, DayStat.count
  end
end
