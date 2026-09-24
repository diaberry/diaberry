require "test_helper"

# The day rule (SPEC §4.4) over the design's scenarios. Every expected value
# is worked out by hand in the comment above it: a date starts the first
# moment the clock you're on reaches its midnight, and never comes back.
class Zones::TimelineTest < ActiveSupport::TestCase
  OSLO = "Europe/Oslo".freeze

  # ---- one home -------------------------------------------------------------

  test "one home with no midnight clock change is the zone it always was" do
    timeline = Zones::Timeline.single(OSLO)

    assert timeline.simple?
    at = Time.utc(2026, 8, 18, 22, 30)
    assert_equal Date.new(2026, 8, 19), timeline.day_of(at)
    assert_equal 30, timeline.clock_minute(at)
    assert_equal 7200, timeline.offset_at(at)
    assert_equal "Oslo", timeline.city_at(at)
    assert_equal 1440, timeline.minutes(Date.new(2026, 8, 19))
  end

  # Oslo springs forward at 02:00 on 29 March: 23 hours. And falls back at
  # 03:00 on 25 October, a clock going back that changes no date: 25 hours,
  # and both 02:30s are the 25th.
  test "the two clock-change days in Oslo" do
    timeline = Zones::Timeline.single(OSLO)

    assert_equal 1380, timeline.minutes(Date.new(2026, 3, 29))
    assert_equal 1500, timeline.minutes(Date.new(2026, 10, 25))
    assert_not timeline.steady?(Date.new(2026, 10, 25))
    assert timeline.steady?(Date.new(2026, 10, 26))

    first, second = Time.utc(2026, 10, 25, 0, 30), Time.utc(2026, 10, 25, 1, 30)
    assert_equal [ Date.new(2026, 10, 25) ] * 2, [ first, second ].map { timeline.day_of(it) }
    assert_equal [ 150, 150 ], [ first, second ].map { timeline.clock_minute(it) }
    assert timeline.holds.empty?
  end

  # Santiago goes back at midnight: at 03:00 UTC on 5 April 2026 the clock
  # shows 24:00 and returns to 23:00 on the 4th. The clock did reach the 5th,
  # so the repeated hour is the 5th's (D15): the 4th is 24 hours long and the
  # 5th 25. Spring forward at midnight on 6 September skips 00:00–01:00, so the
  # 6th starts at 01:00 and is 23 hours.
  test "a clock that goes back at midnight files the repeated hour under the new date" do
    timeline = Zones::Timeline.single("America/Santiago")

    assert_not timeline.simple?
    repeated = Time.utc(2026, 4, 5, 3, 30)
    assert_equal Date.new(2026, 4, 5), timeline.day_of(repeated)
    assert_equal 23 * 60 + 30, timeline.clock_minute(repeated), "the wall really says 23:30"
    assert_equal Date.new(2026, 4, 4), timeline.day_of(Time.utc(2026, 4, 5, 2, 59))
    assert_equal Date.new(2026, 4, 5), timeline.day_of(Time.utc(2026, 4, 5, 4, 0))

    assert_equal [ Time.utc(2026, 4, 4, 3), Time.utc(2026, 4, 5, 3) ], timeline.bounds(Date.new(2026, 4, 4))
    assert_equal 1440, timeline.minutes(Date.new(2026, 4, 4))
    assert_equal 1500, timeline.minutes(Date.new(2026, 4, 5))
    assert_equal 1380, timeline.minutes(Date.new(2026, 9, 6))
    assert_equal Time.utc(2026, 9, 6, 4), timeline.bounds(Date.new(2026, 9, 6)).first
  end

  test "zones with no clock changes never hold and never stretch" do
    %w[Asia/Tokyo Atlantic/Reykjavik].each do |zone|
      timeline = Zones::Timeline.single(zone)
      assert timeline.simple?, zone
      days = (Date.new(2026, 1, 1)..Date.new(2026, 12, 31))
      assert_equal [ 1440 ], days.map { timeline.minutes(it) }.uniq, zone
    end
  end

  test "a zone name that is not one is UTC, as it always was" do
    assert_equal "Etc/UTC", Zones::Timeline.coerce("Mars/Olympus_Mons").zone_at(Time.current).tzinfo.name
    assert_same Zones::Timeline.single(OSLO), Zones::Timeline.coerce(OSLO)
  end

  # ---- trips ------------------------------------------------------------------

  # Oslo (UTC+1 in January) to Tokyo (UTC+9), landing 15:00 Tokyo on 10 Jan:
  # 06:00 UTC, 07:00 in Oslo. The 10th starts at Oslo's midnight (23:00 UTC on
  # the 9th) and ends at Tokyo's (15:00 UTC on the 10th): 16 hours.
  #
  # Home at the start of 20 Jan, read in Oslo (D3): 23:00 UTC on the 19th,
  # 08:00 in Tokyo, which had reached the 20th at its own midnight (15:00 UTC
  # on the 19th). The 20th runs to Oslo's next midnight: 32 hours.
  test "a flight out makes a short day and the flight home a long one" do
    timeline = tokyo_trip

    assert_equal 960, timeline.minutes(Date.new(2026, 1, 10))
    assert_equal 1440, timeline.minutes(Date.new(2026, 1, 11))
    assert_equal 1440, timeline.minutes(Date.new(2026, 1, 19))
    assert_equal 1920, timeline.minutes(Date.new(2026, 1, 20))
    assert_equal 1440, timeline.minutes(Date.new(2026, 1, 21))

    assert_equal "Tokyo", timeline.city_at(Time.utc(2026, 1, 12))
    assert_equal "Oslo", timeline.city_at(Time.utc(2026, 1, 21))
    # 22:00 UTC on the 19th is 07:00 on the 20th in Tokyo and the date is the
    # 20th either side of the return: going back to Oslo's midnight crosses
    # no date.
    assert_equal Date.new(2026, 1, 20), timeline.day_of(Time.utc(2026, 1, 19, 22))
    assert_equal Date.new(2026, 1, 20), timeline.day_of(Time.utc(2026, 1, 19, 23, 30))
    assert_equal 7 * 60, timeline.clock_minute(Time.utc(2026, 1, 19, 22))
    assert_equal 30, timeline.clock_minute(Time.utc(2026, 1, 19, 23, 30))
  end

  # London (UTC+0) to New York (UTC−5): leave 22:00 on 1 Jan, four hours in the
  # air, land 21:00 on 1 Jan local — 02:00 UTC on the 2nd, when London had
  # already shown the 2nd for two hours. The 2nd holds until New York reaches
  # 02:00 on the 2nd, then runs to New York's midnight: 29 hours. The 1st is
  # an ordinary 24.
  test "a night flight west holds the date the plane took off into" do
    timeline = Zones::Timeline.new(
      homes: [ home("Europe/London") ],
      trips: [ trip("America/New_York", arrive: "2026-01-01 21:00", back: "2026-01-08 00:00", home: "Europe/London") ])

    assert_equal 1440, timeline.minutes(Date.new(2026, 1, 1))
    assert_equal 29 * 60, timeline.minutes(Date.new(2026, 1, 2))

    late = Time.utc(2026, 1, 2, 4) # 23:00 on the 1st in New York
    assert_equal Date.new(2026, 1, 2), timeline.day_of(late)
    assert_equal 23 * 60, timeline.clock_minute(late)
    assert_equal Date.new(2026, 1, 2), timeline.day_of(Time.utc(2026, 1, 2, 7))
    assert_equal 1, timeline.holds.length
    assert_equal [ Time.utc(2026, 1, 2, 2).to_i, Time.utc(2026, 1, 2, 7).to_i ],
                 timeline.holds.first.then { [ it.from, it.to ] }
  end

  # New York (UTC−5) home to Oslo (UTC+1), back at 04:00 Oslo on 11 Jan: 03:00
  # UTC, 22:00 on the 10th in New York. The 10th ends at the jump (22 hours,
  # New York midnight to it) and the 11th starts there, running to Oslo's next
  # midnight, 23:00 UTC: 20 hours.
  test "a night flight east starts the next date at the jump" do
    timeline = Zones::Timeline.new(
      homes: [ home(OSLO) ],
      trips: [ trip("America/New_York", arrive: "2026-01-05 15:00", back: "2026-01-11 04:00") ])

    jump = Time.utc(2026, 1, 11, 3)
    assert_equal [ Time.utc(2026, 1, 10, 5), jump ], timeline.bounds(Date.new(2026, 1, 10))
    assert_equal jump, timeline.bounds(Date.new(2026, 1, 11)).first
    assert_equal 22 * 60, timeline.minutes(Date.new(2026, 1, 10))
    assert_equal 20 * 60, timeline.minutes(Date.new(2026, 1, 11))
  end

  # Tokyo, then straight on to Los Angeles, landing 15:00 LA on 10 Jan: 23:00
  # UTC, when Tokyo already read 08:00 on the 11th. The 11th began at Tokyo's
  # midnight (15:00 UTC on the 10th), holds until LA reaches 08:00 on the 11th,
  # and ends at LA's next midnight (08:00 UTC on the 12th): 41 hours. The Tokyo
  # trip was entered running to the 12th and is cut at LA's arrival (D5).
  test "a big jump west makes a 41 hour day, and back-to-back trips are clipped" do
    timeline = Zones::Timeline.new(
      homes: [ home(OSLO) ],
      trips: [ trip("Asia/Tokyo", arrive: "2026-01-04 15:00", back: "2026-01-12 00:00"),
               trip("America/Los_Angeles", arrive: "2026-01-10 15:00", back: "2026-01-16 14:00") ])

    assert_equal 41 * 60, timeline.minutes(Date.new(2026, 1, 11))
    assert_equal %w[Oslo Tokyo Los\ Angeles Oslo], timeline.stretches.map(&:city)
    assert_equal Time.utc(2026, 1, 10, 23).to_i, timeline.stretches[1].to
  end

  # Auckland is UTC+13 in January. Landing 20:00 on 11 Jan is 07:00 UTC, 08:00
  # in Oslo: the 11th runs from Oslo's midnight to Auckland's, 11:00 UTC — 12
  # hours.
  test "a big jump east makes a short day" do
    timeline = Zones::Timeline.new(
      homes: [ home(OSLO) ],
      trips: [ trip("Pacific/Auckland", arrive: "2026-01-11 20:00", back: "2026-01-18 14:00") ])

    assert_equal 12 * 60, timeline.minutes(Date.new(2026, 1, 11))
  end

  # Apia (UTC+13) to Pago Pago (UTC−11), landing 15:00 on 10 Jan Pago Pago:
  # 02:00 UTC on the 11th, 15:00 on the 11th in Apia. The 11th began at Apia's
  # midnight (11:00 UTC on the 10th) and holds until Pago Pago reaches it
  # (11:00 UTC on the 12th): 48 hours.
  test "crossing the date line westward makes a 48 hour day" do
    timeline = Zones::Timeline.new(
      homes: [ home(OSLO) ],
      trips: [ trip("Pacific/Apia", arrive: "2026-01-06 15:00", back: "2026-01-12 00:00"),
               trip("Pacific/Pago_Pago", arrive: "2026-01-10 15:00", back: "2026-01-15 14:00") ])

    assert_equal 48 * 60, timeline.minutes(Date.new(2026, 1, 11))
  end

  # Pago Pago to Apia, arriving at the start of 12 Jan in Apia: 11:00 UTC on the
  # 11th, which is Pago Pago's midnight into the 11th. The clock goes from the
  # 11th's first second straight to the 12th's: the 11th has no hours at all.
  test "crossing the date line eastward skips a date entirely" do
    timeline = Zones::Timeline.new(
      homes: [ home(OSLO) ],
      trips: [ trip("Pacific/Pago_Pago", arrive: "2026-01-06 15:00", back: "2026-01-13 00:00"),
               trip("Pacific/Apia", arrive: "2026-01-12 00:00", back: "2026-01-18 14:00") ])

    skipped = Date.new(2026, 1, 11)
    assert_equal 0, timeline.minutes(skipped)
    assert_equal [ Time.utc(2026, 1, 11, 11) ] * 2, timeline.bounds(skipped)
    assert_equal 1440, timeline.minutes(skipped - 1)
    assert_equal 1440, timeline.minutes(skipped + 1)
    assert_equal Date.new(2026, 1, 12), timeline.day_of(Time.utc(2026, 1, 11, 11))
    assert_equal Date.new(2026, 1, 10), timeline.day_of(Time.utc(2026, 1, 11, 10, 59))
  end

  # India is UTC+5:30, Oslo UTC+2 in summer: three and a half hours ahead, so
  # the day of the flight out is 20 h 30 min.
  test "a half-hour zone moves the day by the half hour" do
    timeline = Zones::Timeline.new(
      homes: [ home(OSLO) ],
      trips: [ trip("Asia/Kolkata", arrive: "2026-06-10 15:00", back: "2026-06-20 00:00") ])

    assert_equal 1440 - 210, timeline.minutes(Date.new(2026, 6, 10))
    assert_equal 1440 + 210, timeline.minutes(Date.new(2026, 6, 20))
  end

  # ---- moves ------------------------------------------------------------------

  # London (UTC+1 in June) to Oslo (UTC+2) at 14:00 Oslo on 1 June, read in the
  # new zone (D3): 12:00 UTC. The 1st runs from London's midnight to Oslo's:
  # 23 hours. Earlier days stay in London.
  test "a move changes the clock from its moment on, and not before" do
    timeline = Zones::Timeline.new(homes: [ home("Europe/London"), home(OSLO, from: "2026-06-01 14:00") ])

    assert_equal 23 * 60, timeline.minutes(Date.new(2026, 6, 1))
    assert_equal Date.new(2026, 5, 31), timeline.day_of(Time.utc(2026, 5, 30, 23, 30))
    assert_equal 30, timeline.clock_minute(Time.utc(2026, 5, 30, 23, 30))
    assert_equal "Oslo", timeline.city_at(Time.utc(2026, 6, 1, 12))
    assert_equal "London", timeline.city_at(Time.utc(2026, 6, 1, 11, 59))
  end

  test "a trip that spans a move ends at the move" do
    timeline = Zones::Timeline.new(
      homes: [ home("Europe/London"), home(OSLO, from: "2026-06-05 00:00") ],
      trips: [ trip("Asia/Tokyo", arrive: "2026-06-01 15:00", back: "2026-06-10 00:00", home: OSLO) ])

    assert_equal %w[London Tokyo Oslo], timeline.stretches.map(&:city)
    assert_equal ActiveSupport::TimeZone[OSLO].parse("2026-06-05 00:00").to_i, timeline.stretches[1].to
  end

  # ---- properties ---------------------------------------------------------------

  # Every instant belongs to exactly the date whose bounds hold it, and the
  # dates tile time with no gap and no overlap.
  test "day_of and bounds agree everywhere, and the days add up" do
    scenarios.each do |name, timeline, dates|
      dates.each_cons(2) do |day, following|
        assert_equal timeline.bounds(day).last, timeline.bounds(following).first, "#{name}: #{day}"
      end

      first, last = timeline.bounds(dates.first).first, timeline.bounds(dates.last).last
      assert_equal ((last - first) / 60).round, dates.sum { timeline.minutes(it) }, name

      (first.to_i...last.to_i).step(17 * 60) do |epoch|
        at = Time.at(epoch).utc
        day = timeline.day_of(at)
        from, to = timeline.bounds(day)
        assert (from <= at && at < to), "#{name}: #{at} is filed on #{day}, bounded #{from}–#{to}"
      end
    end
  end

  private

  def home(zone, from: nil)
    { zone: zone, city: ZonePeriod.city_for(zone),
      from: from && ActiveSupport::TimeZone[zone].parse(from).to_i }
  end

  # Arrival read in the trip's zone, the return in the home zone (D3).
  def trip(zone, arrive:, back:, home: OSLO)
    { zone: zone, city: ZonePeriod.city_for(zone),
      from: ActiveSupport::TimeZone[zone].parse(arrive).to_i,
      to: ActiveSupport::TimeZone[home].parse(back).to_i }
  end

  def tokyo_trip
    Zones::Timeline.new(homes: [ home(OSLO) ],
                        trips: [ trip("Asia/Tokyo", arrive: "2026-01-10 15:00", back: "2026-01-20 00:00") ])
  end

  def scenarios
    january = (Date.new(2026, 1, 1)..Date.new(2026, 1, 22)).to_a
    [
      [ "tokyo", tokyo_trip, january ],
      [ "date line east", Zones::Timeline.new(homes: [ home(OSLO) ], trips: [
        trip("Pacific/Pago_Pago", arrive: "2026-01-06 15:00", back: "2026-01-13 00:00"),
        trip("Pacific/Apia", arrive: "2026-01-12 00:00", back: "2026-01-18 14:00") ]), january ],
      [ "date line west", Zones::Timeline.new(homes: [ home(OSLO) ], trips: [
        trip("Pacific/Apia", arrive: "2026-01-06 15:00", back: "2026-01-12 00:00"),
        trip("Pacific/Pago_Pago", arrive: "2026-01-10 15:00", back: "2026-01-15 14:00") ]), january ],
      [ "santiago", Zones::Timeline.single("America/Santiago"),
        (Date.new(2026, 4, 1)..Date.new(2026, 4, 8)).to_a ],
      [ "oslo autumn", Zones::Timeline.single(OSLO), (Date.new(2026, 10, 20)..Date.new(2026, 10, 28)).to_a ]
    ]
  end
end
