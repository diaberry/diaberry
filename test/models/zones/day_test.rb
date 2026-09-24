require "test_helper"

# One date as the day view draws it (SPEC §8.3), over the design's `tzShowDay`
# scenarios. The copy is the design's, word for word.
class Zones::DayTest < ActiveSupport::TestCase
  OSLO = "Europe/Oslo".freeze

  setup { Current.user = nil }

  test "an ordinary day is exactly the day it always was" do
    day = Zones::Timeline.single(OSLO).day(Date.new(2026, 8, 19))

    assert day.ordinary?
    assert_equal 1440, day.length
    assert_equal [ [ 0, 0 ] ], day.segments
    assert_equal Clock.hour_labels(format: "12h"), day.ticks.map(&:label)
    assert_equal Charts::DayGeometry.grid_lines, Charts::DayGeometry.grid_lines(day)
    assert_equal 754, day.elapsed(Time.utc(2026, 8, 19, 10, 34, 59))
  end

  test "a flight out: a short day, the plane, and what the clock did" do
    day = tokyo.day(Date.new(2026, 1, 10))
    jump = day.jump

    assert_equal 960, day.length
    assert_equal :flight, jump.kind
    assert_equal 420, jump.elapsed
    assert_equal "Travel", jump.kind_label
    assert_equal "Tokyo time from here", jump.title
    assert_equal "7:00 am became 3:00 pm", jump.when_text
    assert_equal [ [ "Clocks", "forward 8 h" ], [ "This day", "16 hours" ], [ "Before", "Oslo time" ] ], jump.rows
    assert_equal [ "12 am", "3 am", "6 am", "5 pm", "8 pm", "11 pm" ], day.ticks.map(&:label)
    assert_nil day.trip_city, "the flight's own day wears the marker, not the pill"
  end

  test "a flight home: a long day with the landing, and the trip's days wear their city" do
    day = tokyo.day(Date.new(2026, 1, 20))

    assert_equal 1920, day.length
    assert_equal :home, day.jump.kind
    assert_equal "Back home", day.jump.kind_label
    assert_equal "Oslo time from here", day.jump.title
    assert_equal "8:00 am became 12:00 am", day.jump.when_text
    assert_equal "Tokyo", tokyo.day(Date.new(2026, 1, 15)).trip_city
    assert_nil tokyo.day(Date.new(2026, 1, 25)).trip_city
  end

  # London to New York, landing 21:00 local: the date is the 2nd and holds.
  test "a night flight west: the clock reads the evening before, and the ticks say so" do
    day = night_west.day(Date.new(2026, 1, 2))

    assert_equal 29 * 60, day.length
    assert_equal "2:00 am became 9:00 pm the day before", day.jump.when_text
    assert_includes day.jump.rows, [ "Date", "Stays 2 Jan until midnight" ]
    tick = day.ticks[1]
    assert_equal [ "10 pm", "−1", "The date before, local time" ], [ tick.label, tick.sup, tick.sup_title ]
    assert_equal(-180, day.wall_at(120))
    assert_equal "1 Jan", day.scrub[:dates][-1]
  end

  test "a night flight east: the next date starts at the jump" do
    before = night_east.day(Date.new(2026, 1, 10))
    after = night_east.day(Date.new(2026, 1, 11))

    assert_equal "10:00 pm became 4:00 am on 11 Jan", before.jump.when_text
    assert_includes before.jump.rows, [ "Next", "11 Jan starts here" ]
    assert_includes after.jump.rows, [ "Started", "At the jump" ]
    assert_equal [ "4 am", "7 am" ], after.ticks.first(2).map(&:label)
  end

  test "a big jump west: 41 hours, ticks every six" do
    timeline = Zones::Timeline.new(homes: [ home(OSLO) ], trips: [
      trip("Asia/Tokyo", "2026-01-04 15:00", "2026-01-12 00:00"),
      trip("America/Los_Angeles", "2026-01-10 15:00", "2026-01-16 14:00") ])
    day = timeline.day(Date.new(2026, 1, 11))

    assert_equal 41 * 60, day.length
    assert_equal "Los Angeles time from here", day.jump.title
    assert_equal [ "Clocks", "back 17 h" ], day.jump.rows.first
    assert_equal [ 0, 360, 720 ], day.ticks.first(3).map(&:elapsed)
  end

  test "the date line eastward: the zero day, and the day before it says what was skipped" do
    skipped = date_line_east.day(Date.new(2026, 1, 11))
    before = date_line_east.day(Date.new(2026, 1, 10))

    assert skipped.zero?
    assert_nil skipped.jump
    assert_equal "You skipped 11 Jan", skipped.zero_title
    assert_equal "You crossed the date line, so your clock went from 10 Jan straight to 12 Jan. " \
                 "All your readings are there, on those two days.", skipped.zero_text
    assert_equal [ Date.new(2026, 1, 10), Date.new(2026, 1, 12) ], [ skipped.previous_date, skipped.next_date ]
    assert_equal "Midnight became 12:00 am on 12 Jan", before.jump.when_text
    assert_includes before.jump.rows, [ "Skipped", "11 Jan" ]
  end

  test "summer time starts and ends, with the sun and the snowflake" do
    oslo = Zones::Timeline.single(OSLO)
    spring = oslo.day(Date.new(2026, 3, 29))
    autumn = oslo.day(Date.new(2026, 10, 25))

    assert_equal [ :summer, "Summer time", "Summer time starts", "2:00 am became 3:00 am" ],
                 [ spring.jump.kind, spring.jump.kind_label, spring.jump.title, spring.jump.when_text ]
    assert_equal [ [ "Clocks", "forward 1 h" ], [ "This day", "23 hours" ] ], spring.jump.rows
    assert_equal [ :winter, "Winter time", "Summer time ends", "3:00 am became 2:00 am" ],
                 [ autumn.jump.kind, autumn.jump.kind_label, autumn.jump.title, autumn.jump.when_text ]
    assert_equal [ "Clocks", "back 1 h" ], autumn.jump.rows.first
    assert_equal [ "12 am", "2 am", "5 am" ], autumn.ticks.first(3).map(&:label)
  end

  test "a move, and India's half hour" do
    move = Zones::Timeline.new(homes: [ home("Europe/London"), home(OSLO, "2026-06-01 14:00") ])
    assert_equal [ :move, "Moved", "Oslo time from here" ],
                 move.day(Date.new(2026, 6, 1)).jump.then { [ it.kind, it.kind_label, it.title ] }

    india = Zones::Timeline.new(homes: [ home(OSLO) ], trips: [ trip("Asia/Kolkata", "2026-06-10 15:00", "2026-06-20 00:00") ])
    day = india.day(Date.new(2026, 6, 10))
    assert_equal [ "Clocks", "forward 3 h 30 min" ], day.jump.rows.first
    assert_equal [ "This day", "20.5 hours" ], day.jump.rows.second
    assert_includes day.ticks.map(&:label), "3:30 pm"
  end

  # D14: a flight and a clock change on one date show the flight.
  test "a day with a flight and summer time shows the flight" do
    timeline = Zones::Timeline.new(homes: [ home(OSLO) ],
                                   trips: [ trip("Asia/Tokyo", "2026-03-29 20:00", "2026-04-05 00:00") ])
    assert_equal :flight, timeline.day(Date.new(2026, 3, 29)).jump.kind
  end

  private

  def home(zone, from = nil)
    { zone: zone, city: ZonePeriod.city_for(zone), from: from && ActiveSupport::TimeZone[zone].parse(from).to_i }
  end

  def trip(zone, arrive, back, home_zone = OSLO)
    { zone: zone, city: ZonePeriod.city_for(zone), from: ActiveSupport::TimeZone[zone].parse(arrive).to_i,
      to: ActiveSupport::TimeZone[home_zone].parse(back).to_i }
  end

  def tokyo = Zones::Timeline.new(homes: [ home(OSLO) ], trips: [ trip("Asia/Tokyo", "2026-01-10 15:00", "2026-01-20 00:00") ])

  def night_west
    Zones::Timeline.new(homes: [ home("Europe/London") ],
                        trips: [ trip("America/New_York", "2026-01-01 21:00", "2026-01-08 00:00", "Europe/London") ])
  end

  def night_east
    Zones::Timeline.new(homes: [ home(OSLO) ], trips: [ trip("America/New_York", "2026-01-05 15:00", "2026-01-11 04:00") ])
  end

  def date_line_east
    Zones::Timeline.new(homes: [ home(OSLO) ], trips: [
      trip("Pacific/Pago_Pago", "2026-01-06 15:00", "2026-01-13 00:00"),
      trip("Pacific/Apia", "2026-01-12 00:00", "2026-01-18 14:00") ])
  end
end
