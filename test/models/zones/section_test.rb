require "test_helper"

# Profile's "My time zone" (SPEC §8.8), in the design's words. Today is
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
