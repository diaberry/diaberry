require "test_helper"

# Profile's "My time zone" (SPEC §8.8), checked word for word. Today is
# 19 Aug 2026 at 12:05 UTC, 14:05 in Oslo.
class Zones::SectionTest < ActiveSupport::TestCase
  NOW = Time.utc(2026, 8, 19, 12, 5)

  setup { @user = with_user }

  def section = Zones::Section.new(user: @user, today: NOW.to_date, now: NOW)

  test "home alone: its city, its clock, and nothing to list" do
    assert_equal "Oslo", section.home
    assert_equal "Your time zone · 2:05 pm", section.home_line
    assert_equal [ 62.5, 30.0 ], section.hands.then { [ it.hour_deg, it.minute_deg ] }
    assert_empty section.trips
    assert_not section.history?
  end

  test "a trip running now, and planned ones after it" do
    trip!("Asia/Tokyo", "2026-08-12", "2026-08-26")
    trip!("America/New_York", "2026-10-02", "2026-10-09")
    trip!("Europe/Lisbon", "2026-12-02 09:00", "2026-12-02 20:00")

    assert_equal "Home · 2:05 pm", section.home_line
    active, *planned = section.trips
    assert_equal [ "Active", "Tokyo · 12–26 Aug", "+7 h", "It’s 9:05 pm there · back in Oslo time on 26 Aug" ],
                 [ active.group, active.title, active.offset, active.detail ]
    assert_equal [ [ "Planned", "Lisbon · 2 Dec", "Part of a day in Lisbon time" ],
                   [ nil, "New York · 2–9 Oct", "7 days in New York time" ] ],
                 planned.map { [ it.group, it.title, it.detail ] }
    # Saved with no minutes, before the start of the day was nine: it reopens at midnight, as it was resolved.
    assert_equal({ tz: { "mode" => "edit", "id" => active.period.id.to_s, "a" => "2026-08-12", "at" => "0",
                         "b" => "2026-08-26", "bt" => "0" } }, active.edit_params)
  end

  test "the history: past trips and moves, newest first, and only the latest move undoes" do
    trip!("Asia/Tokyo", "2026-04-14", "2026-04-28")
    ZonePeriod.homes.sole.update!(zone: "Europe/London", city: "London")
    move!("Europe/Berlin", "2025-03-01")
    move!("Europe/Oslo", "2026-06-01")
    @user.update!(timezone: "Europe/Oslo")

    history = section.history
    assert_equal [ "Moved to Oslo", "Tokyo", "Moved to Berlin" ], history.map(&:text)
    assert_equal [ "from Berlin", "14–28 Apr · +7 h", "from London" ], history.map(&:out)
    assert_equal [ true, true, false ], history.map(&:removable)
    assert_equal [ "Undo move", "Go back to Berlin time from here on?" ], history.first.then { [ it.confirm_label, it.confirm_text ] }
    assert_equal [ "1 Mar", 2025 ], history.last.then { [ it.date, it.year ] }
  end

  # Built the way the page builds it, with the day the timeline says it is, not
  # the UTC date the tests above hand in. Oslo is two hours ahead of UTC in
  # these months, and one in December.
  def standing_at(now, period)
    timeline = Zones::Timeline.for(@user)
    section = Zones::Section.new(user: @user, today: timeline.day_of(now), now: now)
    listed = section.trips.find { it.period == period }
    return :active if listed&.group == "Active"
    return :planned if listed

    section.history.any? { it.period == period } ? :past : :nowhere
  end

  test "a trip east is active until the moment it ends, though the clock there has reached its return date" do
    trip = trip!("Asia/Tokyo", "2026-10-02 09:00", "2026-10-06 09:00")

    assert_equal :planned, standing_at(Time.utc(2026, 10, 1, 23), trip)
    assert_equal :active, standing_at(Time.utc(2026, 10, 2, 1), trip)
    # Tokyo is on 6 Oct from 15:00 UTC, the date it is back in Oslo.
    assert_equal :active, standing_at(Time.utc(2026, 10, 5, 16), trip)
    assert_equal :active, standing_at(Time.utc(2026, 10, 6, 6, 59), trip)
    assert_equal :past, standing_at(Time.utc(2026, 10, 6, 7), trip)
  end

  test "a trip west is not active before the arrival, though home is already on its date" do
    trip = trip!("America/New_York", "2026-10-02 09:00", "2026-10-06 09:00")

    # 00:30 in Oslo on the 2nd, 18:30 on the 1st in New York.
    assert_equal :planned, standing_at(Time.utc(2026, 10, 1, 22, 30), trip)
    assert_equal :active, standing_at(Time.utc(2026, 10, 2, 13), trip)
  end

  test "a trip inside one day is planned, active while it runs, then past" do
    trip = trip!("Europe/Lisbon", "2026-12-02 09:00", "2026-12-02 20:00")

    assert_equal :planned, standing_at(Time.utc(2026, 12, 2, 8), trip)
    assert_equal :active, standing_at(Time.utc(2026, 12, 2, 12), trip)
    assert_equal :past, standing_at(Time.utc(2026, 12, 2, 19, 30), trip)
  end

  private

  def trip!(zone, from, to)
    ZonePeriod.create!(kind: "trip", zone: zone, city: ZonePeriod.city_for(zone),
                       starts_at: ActiveSupport::TimeZone[zone].parse(from),
                       ends_at: ActiveSupport::TimeZone["Europe/Oslo"].parse(to))
  end

  def move!(zone, on)
    ZonePeriod.create!(kind: "home", zone: zone, city: ZonePeriod.city_for(zone),
                       starts_at: ActiveSupport::TimeZone[zone].parse(on))
  end
end
