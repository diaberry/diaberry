require "test_helper"

class ZonePeriodTest < ActiveSupport::TestCase
  setup { @user = with_user }

  test "the account's first home is written with the account" do
    home = ZonePeriod.homes.sole

    assert_equal "Europe/Oslo", home.zone
    assert_equal "Oslo", home.city
    assert_nil home.starts_at
  end

  test "an account made in UTC, the column's own default, still gets its home" do
    User.sole_user.destroy!
    ZonePeriod.delete_all
    create_user(timezone: "UTC")
    assert_equal [ "UTC" ], ZonePeriod.homes.map(&:zone)
  end

  test "users.timezone and the latest home are one fact written twice" do
    @user.update!(timezone: "America/New_York")

    assert_equal [ [ "America/New_York", "New York" ] ], ZonePeriod.homes.map { [ it.zone, it.city ] }
    assert_equal "America/New_York", Current.zones.zone_at(Time.current).tzinfo.name
  end

  test "the place is encrypted at rest" do
    raw = ZonePeriod.connection.select_one("SELECT city, zone FROM zone_periods")
    assert_no_match(/Oslo/, raw["city"])
    assert_no_match(/Oslo/, raw["zone"])
  end

  test "a zone has to be a real one" do
    trip = ZonePeriod.new(kind: "trip", city: "Atlantis", zone: "Atlantis/Central",
                          starts_at: 1.day.ago, ends_at: Time.current)
    assert_not trip.valid?
    assert trip.errors.added?(:zone, "is not a time zone")
  end

  test "trips need both ends, in order, and may not overlap" do
    assert_not trip_on(3, 1).valid?
    assert_not ZonePeriod.new(kind: "trip", city: "Tokyo", zone: "Asia/Tokyo", starts_at: Time.current).valid?

    trip_on(1, 5).save!
    assert_not trip_on(4, 8).valid?, "overlaps the first"
    assert trip_on(5, 8).valid?, "back to back is fine"
  end

  test "a move is dated after the last one" do
    ZonePeriod.create!(kind: "home", zone: "Asia/Tokyo", city: "Tokyo", starts_at: Time.utc(2026, 6, 1))

    earlier = ZonePeriod.new(kind: "home", zone: "Europe/London", city: "London", starts_at: Time.utc(2026, 5, 1))
    assert_not earlier.valid?
    assert_not ZonePeriod.new(kind: "home", zone: "Europe/London", city: "London").valid?, "a second first home"
  end

  # Every page's ETag carries the user's updated_at (SPEC §8.0), and the
  # timeline is memoised per request: both have to turn over on a save.
  test "a save touches the account and drops the memoised timeline" do
    before = Current.zones
    travel 1.minute do
      trip_on(1, 5).save!
      assert_operator @user.reload.updated_at, :>, 30.seconds.ago
    end
    assert_not_same before, Current.zones
    assert_equal "Tokyo", Current.zones.city_at(Time.utc(2026, 8, 3))
  end

  private

  def trip_on(from, to)
    ZonePeriod.new(kind: "trip", city: "Tokyo", zone: "Asia/Tokyo",
                   starts_at: Time.utc(2026, 8, from), ends_at: Time.utc(2026, 8, to))
  end
end
