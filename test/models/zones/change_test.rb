require "test_helper"

# Saving, removing and undoing in the time zone window (SPEC §3.23, §8.8):
# the rows, then the days they reach filed again — inline up to 92 days, a
# job past that (D10).
class Zones::ChangeTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @user = with_user
    Current.user = @user
    # A reading every hour for a fortnight, filed in Oslo.
    oslo = ActiveSupport::TimeZone["Europe/Oslo"]
    GlucoseReading.import((0...(14 * 24)).map do |hour|
      at = Time.utc(2026, 8, 8) + hour.hours
      { measured_at: at, value_mgdl: 120, source_uid: "h#{hour}", day: at.in_time_zone(oslo).to_date }
    end)
    GlucoseReading.distinct.pluck(:day).each { DayStat.recompute(it, user: @user) }
  end

  test "a trip saved files its days in its zone, and removing it files them back" do
    before = filing
    trip = Zones::Change.save(draft(zone: "Asia/Tokyo", kind: "trip", a: "2026-08-12", b: "2026-08-16"))

    # 15:00 UTC on the 12th is midnight into the 13th in Tokyo.
    assert_equal Date.new(2026, 8, 13), GlucoseReading.find_by!(measured_at: Time.utc(2026, 8, 12, 15)).day
    assert Zones::Verify.new(user: @user).run.clean?

    Zones::Change.remove_trip(trip)
    assert_equal before, filing
    assert Zones::Verify.new(user: @user).run.clean?
  end

  test "changing a trip's dates files both its old days and its new ones" do
    trip = Zones::Change.save(draft(zone: "Asia/Tokyo", kind: "trip", a: "2026-08-10", b: "2026-08-12"))
    Zones::Change.save(draft(mode: "edit", id: trip.id.to_s, a: "2026-08-15", b: "2026-08-17"))

    assert_equal [ Date.new(2026, 8, 15), Date.new(2026, 8, 17) ],
                 trip.reload.then { [ it.starts_at.in_time_zone("Asia/Tokyo").to_date, it.ends_at.in_time_zone("Europe/Oslo").to_date ] }
    assert Zones::Verify.new(user: @user).run.clean?
  end

  test "a move makes a new home, follows it with users.timezone, and ends a trip running then" do
    running = Zones::Change.save(draft(zone: "Asia/Tokyo", kind: "trip", a: "2026-08-10", b: "2026-08-30"))
    travel_to Time.utc(2026, 8, 22) do
      home = Zones::Change.save(draft(zone: "Europe/London", kind: "move", a: "2026-08-15"))

      assert_equal "Europe/London", @user.reload.timezone
      assert_equal home.starts_at, running.reload.ends_at
      assert Zones::Verify.new(user: @user).run.clean?

      assert Zones::Change.undo_move(home)
      assert_equal "Europe/Oslo", @user.reload.timezone
      assert Zones::Verify.new(user: @user).run.clean?
    end
  end

  test "only the latest move can be undone, and never the first home" do
    assert_not Zones::Change.undo_move(ZonePeriod.homes.sole)
  end

  test "a move long ago is re-filed by a job, and Profile says so meanwhile" do
    assert_enqueued_with(job: RefileDaysJob) do
      Zones::Change.save(draft(zone: "Europe/London", kind: "move", a: "2025-01-10"))
    end
    assert Zones::Change.refiling?

    perform_enqueued_jobs
    assert_not Zones::Change.refiling?
    assert Zones::Verify.new(user: @user).run.clean?
  end

  test "a draft that is not ready saves nothing" do
    assert_nil Zones::Change.save(draft(zone: "Asia/Tokyo", kind: "trip", a: "2026-08-12"))
    assert_equal 1, ZonePeriod.count
  end

  private

  def draft(**values) = Zones::Draft.new(values, user: @user, today: Date.new(2026, 8, 22))

  def filing = GlucoseReading.order(:source_uid).pluck(:source_uid, :day)
end
