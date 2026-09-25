require "test_helper"

# The time zone window's logic (SPEC §8.8), the design's `tzVals` word for
# word. Today is 19 Aug 2026, home is Oslo.
class Zones::DraftTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 19)

  setup do
    @user = with_user
  end

  def draft(**values) = Zones::Draft.new(values, user: @user, today: TODAY)

  test "an empty window asks where, and nothing else yet" do
    subject = draft(mode: "new")

    assert_equal "Change time zone", subject.title
    assert_not subject.city_chosen?
    assert_not subject.show_kind?
    assert_not subject.show_foot?
  end

  test "a city chosen says its time and asks travelling or moved" do
    travel_to Time.utc(2026, 8, 19, 12, 5) do
      subject = draft(zone: "Asia/Tokyo", city: "Tokyo")

      assert_equal "It’s 9:05 pm there · +7 h from Oslo", subject.city_now
      assert_equal [ [ "I’m travelling", "Oslo stays your home." ],
                     [ "I moved", "Tokyo becomes your time zone from now on." ] ],
                   subject.kinds.map { [ it.title, it.sub ] }
      assert_equal "It’s 2:05 pm there · same time as Oslo", draft(zone: "Europe/Berlin").city_now
    end
  end

  test "a city name is kept only if it is a name for that zone" do
    assert_equal "Tokyo", draft(zone: "Asia/Tokyo", city: "<b>Somewhere</b>").city
    assert_equal "Osaka", draft(zone: "Asia/Tokyo", city: "Osaka").city
    assert_equal "Tokyo", draft(zone: "Asia/Tokyo", city: "Japan").city, "a country picks the city that names its time"
    assert_not draft(zone: "Mars/Olympus").city_chosen?
  end

  test "a trip home is refused, and so are dates the wrong way round" do
    assert_equal "That’s already your home time zone. Pick where you’re going.",
                 draft(zone: "Europe/Oslo", kind: "trip").problem
    wrong = draft(zone: "Asia/Tokyo", kind: "trip", a: "2026-08-20", b: "2026-08-12")
    assert_equal "The day you’re back is before the day you arrived.", wrong.problem
    assert_not wrong.ready?
  end

  test "a trip says what will happen, in the design's words" do
    subject = draft(zone: "Asia/Tokyo", city: "Tokyo", kind: "trip", a: "2026-08-12", b: "2026-08-26")
    assert_equal "From 12 to 26 Aug, Diaberry will show your glucose, insulin and carbs in Tokyo time. " \
                 "Everything else stays in Oslo time.", subject.summary
    assert subject.ready?

    across = draft(zone: "Asia/Tokyo", kind: "trip", a: "2026-08-30", b: "2026-09-02")
    assert_match(/\AFrom 30 Aug to 2 Sep, /, across.summary)
    one_day = draft(zone: "Asia/Tokyo", kind: "trip", a: "2026-08-12", at: "180", b: "2026-08-12", bt: "1320")
    assert_match(/\AOn 12 Aug, /, one_day.summary)
  end

  # D3, and trap T8: the arrival is read in the trip's zone, the return in
  # the home zone. 15:00 in New York is 19:00 UTC; 04:00 in Oslo is 02:00 UTC.
  test "the arrival is read in the trip's zone and the return at home" do
    subject = draft(zone: "America/New_York", kind: "trip", a: "2026-08-12", at: "900", b: "2026-08-20", bt: "240")

    assert_equal Time.utc(2026, 8, 12, 19), subject.attributes[:starts_at]
    assert_equal Time.utc(2026, 8, 20, 2), subject.attributes[:ends_at]
    assert_equal [ 900, 240 ], subject.attributes.values_at(:start_minute, :end_minute)
    assert_equal Time.utc(2026, 8, 12, 4), draft(zone: "America/New_York", kind: "trip", a: "2026-08-12",
                                                 b: "2026-08-20").attributes[:starts_at], "empty is the start of the day"
  end

  test "an overlapping trip is refused, and back to back is fine" do
    trip!("Asia/Tokyo", "2026-08-12", "2026-08-26")

    clash = draft(zone: "America/New_York", kind: "trip", a: "2026-08-20", b: "2026-08-30")
    assert_equal "This overlaps your Tokyo trip, 12–26 Aug. Change that one first.", clash.problem
    assert draft(zone: "America/New_York", kind: "trip", a: "2026-08-26", b: "2026-08-30").ready?
  end

  test "a move: from when, what stays, and a trip it ends" do
    trip!("Asia/Tokyo", "2026-08-12", "2026-08-26")

    assert_equal "You’re already on Oslo time.", draft(zone: "Europe/Oslo", kind: "move").problem
    subject = draft(zone: "Europe/London", city: "London", kind: "move", a: "2026-08-15")
    assert_equal "From 15 Aug, Diaberry will show your glucose, insulin and carbs in London time. " \
                 "Earlier days stay in Oslo time. Your Tokyo trip ends that day.", subject.summary
    assert_equal({ zone: "Europe/London", city: "London", starts_at: Time.utc(2026, 8, 14, 23),
                   start_minute: nil, kind: "home" }, subject.attributes)
  end

  test "a move cannot come before the last one" do
    ZonePeriod.create!(kind: "home", zone: "Europe/London", city: "London",
                       starts_at: ActiveSupport::TimeZone["Europe/London"].parse("2026-06-01"))
    @user.update!(timezone: "Europe/London")

    assert_equal "That’s before your last move, on 1 Jun.",
                 draft(zone: "Asia/Tokyo", kind: "move", a: "2026-05-20").problem
  end

  test "changing a trip's dates keeps its city and may keep its home zone" do
    trip = trip!("Asia/Tokyo", "2026-08-12", "2026-08-26")
    subject = draft(mode: "edit", id: trip.id.to_s, a: "2026-08-13", b: "2026-08-26")

    assert_equal "Tokyo · change dates", subject.title
    assert_not subject.can_change_city?
    assert_not subject.show_kind?
    assert subject.ready?, "its own dates are not an overlap"
  end

  test "the date questions: chips, a month with the days before arrival greyed, and the time" do
    subject = draft(zone: "Asia/Tokyo", kind: "trip", a: TODAY.iso8601, cal_b: "2026-08")
    arrive, back = subject.fields

    assert_equal [ "When did you arrive?", "When are you back home?" ], [ arrive.question, back.question ]
    assert_equal [ true, false, false ], arrive.chips.map(&:on)
    assert_equal "August 2026", back.calendar.label
    cells = back.calendar.cells.compact
    assert cells.find { it.date == TODAY - 1 }.off
    assert_not cells.find { it.date == TODAY }.off
    assert_equal [ "Start of the day", "" ], arrive.times.first
    assert_equal 49, arrive.times.length
    assert_equal [ "12:00 am", "0" ], arrive.times.second
    assert_equal [ "11:30 pm", "1410" ], arrive.times.last
  end

  test "a date picked from the month names itself on its chip" do
    subject = draft(zone: "Asia/Tokyo", kind: "trip", a: "2026-08-03")
    assert_equal "3 Aug", subject.fields.first.chips.last.label
    assert_equal "3 Aug 2025", draft(zone: "Asia/Tokyo", kind: "move", a: "2025-08-03").fields.first.chips.last.label
  end

  private

  def trip!(zone, from, to)
    ZonePeriod.create!(kind: "trip", zone: zone, city: ZonePeriod.city_for(zone),
                       starts_at: ActiveSupport::TimeZone[zone].parse(from),
                       ends_at: ActiveSupport::TimeZone["Europe/Oslo"].parse(to))
  end
end
