require "test_helper"

# A report's line about days lived on another clock (SPEC §8.7, D17).
class Zones::FootnoteTest < ActiveSupport::TestCase
  OSLO = ActiveSupport::TimeZone["Europe/Oslo"]
  AUGUST = (Date.new(2026, 8, 1)..Date.new(2026, 8, 31))

  setup { @user = with_user }

  test "a period at home says nothing" do
    assert_nil Zones::Footnote.for(AUGUST)
  end

  test "a trip counts its days, in its city's name" do
    trip!("America/New_York", "2026-08-03", "2026-08-10")
    assert_equal "7 of these days are in New York time.", Zones::Footnote.for(AUGUST)
    assert_equal "1 of these days is in New York time.",
                 Zones::Footnote.for(Date.new(2026, 8, 9)..Date.new(2026, 8, 12))
  end

  test "more than one place is another time zone" do
    trip!("America/New_York", "2026-08-03", "2026-08-10")
    trip!("Asia/Tokyo", "2026-08-20", "2026-08-22")
    assert_equal "9 of these days are in another time zone.", Zones::Footnote.for(AUGUST)
  end

  test "the days before a move were on the old home's clock" do
    ZonePeriod.homes.sole.update!(zone: "Europe/London", city: "London")
    ZonePeriod.create!(kind: "home", zone: "Europe/Oslo", city: "Oslo", starts_at: OSLO.parse("2026-08-29"))
    @user.update_column(:timezone, "Europe/Oslo")
    Current.zones = nil

    assert_equal "28 of these days are in London time.", Zones::Footnote.for(AUGUST)
  end

  private

  def trip!(zone, from, to)
    ZonePeriod.create!(kind: "trip", zone: zone, city: ZonePeriod.city_for(zone),
                       starts_at: ActiveSupport::TimeZone[zone].parse(from), ends_at: OSLO.parse(to))
  end
end
