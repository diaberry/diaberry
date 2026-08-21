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
end
