require "test_helper"

class Charts::BasalPathTest < ActiveSupport::TestCase
  DAY = Date.new(2026, 8, 18)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    @midnight = DAY.in_time_zone("UTC").beginning_of_day
    @profile = BasalProfile.create!(
      starts_at: @midnight - 30.days, source_uid: "p1",
      schedule: [ { "minutes" => 0, "rate" => 0.8 }, { "minutes" => 720, "rate" => 1.2 } ]
    )
  end

  def temp(minute, rate, duration, automatic: false, yesterday: false)
    at = @midnight + minute.minutes - (yesterday ? 1.day : 0)
    Treatment.new(occurred_at: at, day: yesterday ? DAY - 1 : DAY, kind: "temp_basal",
                  rate: rate, duration_min: duration, automatic: automatic)
  end

  test "with no temp basals the day is just the scheduled profile" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile, temp_basals: [])

    assert_equal 2, path.segments.length
    assert_equal [ 0, 720 ], path.segments.map(&:start_min)
    assert_equal [ 720, 720 ], path.segments.map(&:len_min)
    assert_equal [ 0.8, 1.2 ], path.segments.map(&:rate)
    assert_in_delta 24.0, path.total_units, 0.0001
  end

  test "a temp basal overrides the profile for exactly its duration" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile,
                                 temp_basals: [ temp(60, 0.0, 120) ])

    assert_equal [ 0, 60, 180, 720 ], path.segments.map(&:start_min)
    assert_equal [ 0.8, 0.0, 0.8, 1.2 ], path.segments.map(&:rate)
    assert_in_delta 22.4, path.total_units, 0.0001
  end

  test "a later temp basal wins where two overlap" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile,
                                 temp_basals: [ temp(60, 2.0, 120), temp(120, 0.5, 60) ])

    rates = path.segments.map { [ it.start_min, it.rate ] }
    assert_includes rates, [ 60, 2.0 ]
    assert_includes rates, [ 120, 0.5 ]
    assert_includes rates, [ 180, 0.8 ]
  end

  test "a temp basal that began yesterday still covers this morning" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile,
                                 temp_basals: [ temp(1380, 1.5, 120, yesterday: true) ])

    assert_equal 1.5, path.segments.first.rate
    assert_equal 60, path.segments.first.len_min
  end

  test "segments always cover the whole day exactly once" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile,
                                 temp_basals: [ temp(100, 1.7, 45), temp(900, 0.3, 200) ])

    assert_equal 0, path.segments.first.start_min
    assert_equal 1440, path.segments.last.end_min
    path.segments.each_cons(2) { |a, b| assert_equal a.end_min, b.start_min }
    assert_equal 1440, path.segments.sum(&:len_min)
  end

  test "automated minutes count only automated temp basals" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile,
                                 temp_basals: [ temp(0, 0.9, 600, automatic: true), temp(700, 0.9, 100) ])

    assert path.any_automated?
    assert_equal 600, path.automated_minutes
  end

  test "overlapping automated basals are not double counted" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile,
                                 temp_basals: [ temp(0, 0.9, 120, automatic: true),
                                                temp(60, 1.1, 120, automatic: true) ])

    assert_equal 180, path.automated_minutes
  end

  test "with no profile at all the day is flat zero until a temp basal says otherwise" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: nil, temp_basals: [ temp(0, 1.0, 60) ])

    assert_in_delta 1.0, path.total_units, 0.0001
    assert_equal 0.0, path.segments.last.rate
  end

  # ---- chart geometry (SPEC §8.3.3) --------------------------------------

  # The axis follows the day rather than a fixed ceiling: on someone whose basal
  # never passes 0.4 a fixed 2.6 drew a flat line along the floor and hid the
  # shape the chart is for (SPEC §8.3.3).
  test "the scale is the day's own maximum, rounded up to a half unit" do
    ordinary = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile, temp_basals: [])
    assert_in_delta 1.5, ordinary.scale, 0.001

    busy = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile,
                                 temp_basals: [ temp(0, 3.4, 60) ])
    assert_in_delta 3.5, busy.scale, 0.001
  end

  test "zero sits on the baseline and the scale at the top of the plot" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile, temp_basals: [])

    assert_equal Charts::BasalPath::BASELINE, path.y(0)
    assert_in_delta Charts::BasalPath::BASELINE - Charts::BasalPath::FULL_HEIGHT,
                    path.y(path.scale), 0.05
    assert_operator path.y(1.0), :<, path.y(0.5)
    # the label describes the height it is drawn at
    assert_equal path.y(path.scale), path.axis_labels.first[:y]
  end

  test "a rate above the scale is pinned to the top rather than drawn outside" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile, temp_basals: [])

    assert_in_delta Charts::BasalPath::BASELINE - Charts::BasalPath::FULL_HEIGHT,
                    path.y(99.0), 0.05
  end

  test "the step path holds each rate across its own span" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile, temp_basals: [])
    level = path.y(0.8)
    second = path.y(1.2)

    assert_equal "M 46.0 #{level} L 523.0 #{level} L 523.0 #{second} L 1000.0 #{second}",
                 path.step_path
  end

  test "the area path closes the same line down to the baseline" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile, temp_basals: [])

    assert path.area_path.start_with?(path.step_path)
    assert path.area_path.end_with?("L 1000 #{Charts::BasalPath::BASELINE} L 46.0 #{Charts::BasalPath::BASELINE} Z")
  end

  test "a day with no basal at all draws a flat line on the baseline" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: nil, temp_basals: [])

    assert_equal 0.0, path.total_units
    assert_equal "M 46.0 90.0 L 1000.0 90.0", path.step_path
  end

  test "the note says how much was delivered" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile, temp_basals: [])

    assert_equal "24.0 U delivered", path.note
  end

  test "samples carry the span and rate of each segment" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile, temp_basals: [])

    assert_equal [ [ 0, 720, 0.8 ], [ 720, 720, 1.2 ] ], path.samples
  end

  # ---- the two odd days a year -------------------------------------------

  FLAT = -> { BasalProfile.new(schedule: [ { "minutes" => 0, "rate" => 1.0 } ]) }

  test "the fall-back day delivers twenty-five hours of basal" do
    # Oslo leaves summer time on 25 Oct 2026: the day has 1500 minutes.
    path = Charts::BasalPath.new(Date.new(2026, 10, 25), timezone: "Europe/Oslo",
                                 profile: FLAT.call, temp_basals: [])

    assert_in_delta 25.0, path.total_units, 0.001
    # The chart still spans 00:00–24:00: nothing draws past the right edge.
    assert path.step_path.split.select { it.match?(/\A[\d.]+\z/) }
              .each_slice(2).all? { |x, _| x.to_f <= Charts::DayGeometry::WIDTH }
  end

  test "the spring-forward day delivers twenty-three" do
    # Oslo enters summer time on 29 Mar 2026: the day has 1380 minutes.
    path = Charts::BasalPath.new(Date.new(2026, 3, 29), timezone: "Europe/Oslo",
                                 profile: FLAT.call, temp_basals: [])

    assert_in_delta 23.0, path.total_units, 0.001
  end

  test "the schedule is read in wall-clock time across a transition" do
    # 0.5 U/h until 04:00 wall clock, 2.0 U/h after. On the fall-back day the
    # elapsed hour count to 04:00 is five, not four — 02:00–03:00 happens
    # twice, at the old rate.
    profile = BasalProfile.new(schedule: [ { "minutes" => 0, "rate" => 0.5 },
                                           { "minutes" => 240, "rate" => 2.0 } ])
    path = Charts::BasalPath.new(Date.new(2026, 10, 25), timezone: "Europe/Oslo",
                                 profile: profile, temp_basals: [])

    # 5 wall... elapsed hours at 0.5 + 20 at 2.0
    assert_in_delta (5 * 0.5) + (20 * 2.0), path.total_units, 0.001
  end

  test "rate_now is the segment running at the cut, and nothing on a finished day" do
    day = DAY
    path = Charts::BasalPath.new(day, timezone: "UTC", profile: @profile, temp_basals: [])

    at_noon = Charts::NowMarker.new(day, today: day, timezone: "UTC",
                                    now: @midnight + 13.hours)
    assert_in_delta 1.2, path.rate_now(at_noon), 0.001

    at_dawn = Charts::NowMarker.new(day, today: day, timezone: "UTC",
                                    now: @midnight + 5.hours)
    assert_in_delta 0.8, path.rate_now(at_dawn), 0.001

    finished = Charts::NowMarker.new(day, today: day + 1, timezone: "UTC")
    assert_nil path.rate_now(finished)
    assert_nil path.rate_now(nil)
  end

  test "the ceiling follows the day's maximum in half-unit steps" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: @profile,
                                 temp_basals: [ temp(0, 1.7, 60) ])

    assert_in_delta 2.0, path.ceiling, 0.001
    assert_equal [ "2.0", "0" ], path.axis_labels.map { it[:label] }
  end

  test "a quiet day still gets a half-unit ceiling" do
    quiet = BasalProfile.create!(starts_at: @midnight - 40.days, source_uid: "p-quiet",
                                 schedule: [ { "minutes" => 0, "rate" => 0.1 } ])
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: quiet, temp_basals: [])

    assert_in_delta 0.5, path.ceiling, 0.001
  end

  test "a day with no basal at all still has a scale to draw against" do
    path = Charts::BasalPath.new(DAY, timezone: "UTC", profile: nil, temp_basals: [])

    assert_in_delta 0.5, path.ceiling, 0.001
  end
end
