require "test_helper"

# The day view's charts on days the clock changed (SPEC §8.3): everything is
# placed at its elapsed minute across the day's real length, and a clock is
# only ever read, never drawn on. On an ordinary day the two are the same
# number, which is how a mix-up hides — so every day here is one where they
# are not: 29, 41, 23, 25 and 0 hours.
class Charts::JumpDayGeometryTest < ActiveSupport::TestCase
  OSLO = "Europe/Oslo".freeze

  setup do
    @user = with_user
    @profile = BasalProfile.create!(starts_at: Time.utc(2025, 1, 1), source_uid: "p",
                                    schedule: [ { "minutes" => 0, "rate" => 0.5 }, { "minutes" => 180, "rate" => 1.5 } ])
  end

  # London to New York, landing 21:00 local on the 1st: the 2nd is 29 hours
  # and its 02:00 UTC is 120 minutes in.
  test "a 29 hour day places the dots and the doses at their elapsed minute" do
    day = night_west.day(Date.new(2026, 1, 2))
    landed = Time.utc(2026, 1, 2, 2)
    reading = GlucoseReading.new(measured_at: landed, value_mgdl: 120)
    trace = Charts::DayTrace.new([ reading ], low: 70.0, high: 180.0, units: "mmol", zones: night_west, day: day)

    assert_equal [ [ 120, 120 ] ], trace.samples
    assert_equal Charts::DayGeometry.x(120, 1740), trace.points.first.x
    assert_in_delta 46 + 120.0 / 1740 * 954, trace.points.first.x, 0.1

    dose = Treatment.new(occurred_at: landed + 1.hour, kind: "bolus", insulin: 2.0)
    assert_equal [ [ 180, 2.0 ] ], Charts::BolusBars.new([ dose ], zones: night_west, day: day).samples
  end

  # The basal schedule speaks clock minutes; the path is elapsed. On the day
  # Oslo springs forward, 150 minutes in is 03:30 on the wall — past the
  # 03:00 step, which falls at 120 elapsed.
  test "a 23 hour day looks the schedule up by the clock and draws it to the edge" do
    path = Charts::BasalPath.new(Date.new(2026, 3, 29), zones: OSLO, profile: @profile, temp_basals: [],
                                                        real_length: true)

    assert_equal [ [ 0, 120, 0.5 ], [ 120, 1260, 1.5 ] ], path.samples
    assert_equal 1380, path.segments.sum(&:len_min)
    assert path.step_path.end_with?("L 1000.0 #{path.y(1.5)}")
  end

  test "a 25 hour day runs the on-board lane to its real end" do
    lane = Charts::OnBoardLane.new(Date.new(2026, 10, 25), zones: OSLO, samples: [])
    assert_equal 1500, lane.minutes.last
    assert_equal 1000.0, lane.send(:x, 1500)
  end

  # Tokyo to Los Angeles: the 11th is 41 hours. An adjustment with no end
  # time reaches the day's own end, and its card writes the wall clock: 480
  # minutes in, LA read 15:00 on the 10th.
  test "a 41 hour day stretches the adjustment lane and writes its clock" do
    timeline = big_west
    day = Date.new(2026, 1, 11)
    start = timeline.bounds(day).first + 480.minutes
    row = Treatment.new(occurred_at: start, kind: "override", label: "Sleep", indefinite: true, source_uid: "a",
                        updated_at: Time.current)
    lane = Charts::AdjustmentLane.new(day, zones: timeline, rows: [ row ], units: "mmol")
    pill = lane.pills.sole

    assert_equal [ 480, 41 * 60 ], [ pill.start_min, pill.end_min ]
    assert_equal "3:00 pm onwards", pill.when_text
    assert_equal Charts::DayGeometry.x(480, 41 * 60), pill.x
  end

  test "the now marker is elapsed on the day's axis" do
    timeline = night_west
    day = timeline.day(Date.new(2026, 1, 2))
    marker = Charts::NowMarker.new(Date.new(2026, 1, 2), today: Date.new(2026, 1, 2), zones: timeline,
                                                         now: Time.utc(2026, 1, 2, 3), day: day)
    assert_equal 180, marker.cut_minute
    assert_equal Charts::DayGeometry.x(180, 1740), marker.x
  end

  # A date the clock jumped over has no length; nothing may divide by it.
  test "a zero day draws nothing and divides by nothing" do
    zones = Zones::Timeline.new(homes: [ home(OSLO) ], trips: [
      trip("Pacific/Pago_Pago", "2026-01-06 15:00", "2026-01-13 00:00"),
      trip("Pacific/Apia", "2026-01-12 00:00", "2026-01-18 14:00") ])
    date = Date.new(2026, 1, 11)

    assert_equal 0, zones.minutes(date)
    assert_equal 46.0, Charts::DayGeometry.x(0, 0)
    assert_equal 0, Charts::DayGeometry.minute_at(500, 0)
    path = Charts::BasalPath.new(date, zones: zones, profile: @profile, temp_basals: [], real_length: true)
    assert_empty path.segments
    assert_equal "", path.step_path
    assert_equal 0, Charts::OnBoardLane.new(date, zones: zones, samples: []).minutes.last
    assert_nil DayStat.recompute(date, user: @user, zones: zones)
  end

  # And the day nobody travelled: drawn with a day or without it, the same.
  test "an ordinary day draws identically on elapsed minutes" do
    date = Date.new(2026, 8, 19)
    day = Current.zones.day(date)
    midnight = Current.zones.bounds(date).first
    readings = (0...288).map { GlucoseReading.new(measured_at: midnight + (it * 5 + 0.4).minutes, value_mgdl: 90 + it % 50) }
    doses = [ Treatment.new(occurred_at: midnight + 13.hours + 7.minutes, kind: "bolus", insulin: 3.5) ]
    trace = ->(d) { Charts::DayTrace.new(readings, low: 70.0, high: 180.0, units: "mmol", day: d).points.map(&:to_h) }

    assert_equal trace.(nil), trace.(day)
    assert_equal Charts::BolusBars.new(doses).bars.map(&:to_h), Charts::BolusBars.new(doses, day: day).bars.map(&:to_h)
    now = midnight + 14.hours + 3.minutes
    assert_equal Charts::NowMarker.new(date, today: date, now: now).x,
                 Charts::NowMarker.new(date, today: date, now: now, day: day).x
    assert_equal Charts::BasalPath.new(date, profile: @profile, temp_basals: []).step_path,
                 Charts::BasalPath.new(date, profile: @profile, temp_basals: [], real_length: true).step_path
  end

  private

  def home(zone) = { zone: zone, city: ZonePeriod.city_for(zone), from: nil }

  def trip(zone, arrive, back, home_zone = OSLO)
    { zone: zone, city: ZonePeriod.city_for(zone), from: ActiveSupport::TimeZone[zone].parse(arrive).to_i,
      to: ActiveSupport::TimeZone[home_zone].parse(back).to_i }
  end

  def night_west
    Zones::Timeline.new(homes: [ home("Europe/London") ],
                        trips: [ trip("America/New_York", "2026-01-01 21:00", "2026-01-08 00:00", "Europe/London") ])
  end

  def big_west
    Zones::Timeline.new(homes: [ home(OSLO) ], trips: [
      trip("Asia/Tokyo", "2026-01-04 15:00", "2026-01-12 00:00"),
      trip("America/Los_Angeles", "2026-01-10 15:00", "2026-01-16 14:00") ])
  end
end
