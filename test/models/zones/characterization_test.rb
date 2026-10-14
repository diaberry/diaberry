require "test_helper"

# What a person who never travels sees today, pinned before the time zone
# timeline replaced `users.timezone` underneath it (SPEC §4.4). Each digest is
# the output of one reader over the synthetic seed, in Oslo and in New York,
# across both of their clock changes. The timeline must reproduce every one of
# them to the byte: if a digest here moves, behaviour changed, and the fix is
# the code, never the digest.
#
# Charts are pinned in two halves. On an ordinary day the day view's clock
# minute and elapsed minute are the same number and must stay so. On the two
# clock-change days the charts draw at 23 and 25 hours from Stage 2 on
# (SPEC §8.3), so those digests are the old drawing, kept only until then.
class ZonesCharacterizationTest < ActiveSupport::TestCase
  RUNS = {
    spring: { now: Time.utc(2026, 4, 1, 12), days: 26 },
    fall: { now: Time.utc(2025, 11, 4, 12), days: 12 }
  }.freeze

  CLOCK_CHANGES = {
    "Europe/Oslo" => [ Date.new(2026, 3, 29), Date.new(2025, 10, 26) ],
    "America/New_York" => [ Date.new(2026, 3, 8), Date.new(2025, 11, 2) ]
  }.freeze

  EXPECTED = {
    [ "Europe/Oslo", :spring ] => {
      today: "43f55f901fde58f5",
      filing: "e959890c16dd9d30",
      day_stats: "1d1e65499690b60b",
      day_length: "b9a989c9426deccf",
      minutes_elapsed: "297469b9539e9cd3",
      charts_ordinary: "0b4dcad35459f1fa",
      charts_clock_change: "f3807facf4b25c62",
      slots: "533986106e3d2929",
      candidates: "49b78be6b252dfd3",
      patterns: "ee48f009b05b1cbe",
      report: "ad76d2125f97cf3a"
    },
    [ "Europe/Oslo", :fall ] => {
      today: "de0adc941979d4fc",
      filing: "1378d35af6655532",
      day_stats: "8f4ba7764f047974",
      day_length: "3e53ba7b27ddd3b7",
      minutes_elapsed: "c2862cbdeb156e30",
      charts_ordinary: "01b21b59d194e088",
      charts_clock_change: "129b1013c562a86f",
      slots: "47dc922204b3bef4",
      candidates: "67e43f3df4948f31",
      patterns: "6e3ac7356d8814f0",
      report: "0c3291e3438d0e01"
    },
    [ "America/New_York", :fall ] => {
      today: "de0adc941979d4fc",
      filing: "abfe3cf965d01bce",
      day_stats: "cac2418762cc5702",
      day_length: "7dc0572d8eea9470",
      minutes_elapsed: "dbe0b1b571c7c5f4",
      charts_ordinary: "77081b2a6f141d7a",
      charts_clock_change: "3d5eae8f97e843f4",
      slots: "a97c8c11303e2da8",
      candidates: "2af4f0c1b2cca3e8",
      patterns: "92075ce5890083f2",
      report: "53769e544935e5fa"
    },
    [ "America/New_York", :spring ] => {
      today: "43f55f901fde58f5",
      filing: "1919cba2f933a762",
      day_stats: "076064af9bfed347",
      day_length: "02497bf5c8961907",
      minutes_elapsed: "b2691b0efcdc35ab",
      charts_ordinary: "392c2cd41fb9855f",
      charts_clock_change: "2e9e6b890d6518a7",
      slots: "34325ea8cc6ad01c",
      candidates: "bf0ce1447d89150e",
      patterns: "cc29836bec69cd74",
      report: "8dbeda84f8f2ded6"
    }
  }.freeze

  EXPECTED.each_key do |zone, run|
    test "#{zone} across the #{run} clock change reads exactly as before" do
      assert_digests zone, run
    end
  end

  private

  def assert_digests(zone, run)
    now, days = RUNS.fetch(run).values_at(:now, :days)
    actual = travel_to(now) do
      seed(zone, days)
      digests(zone)
    end

    if ENV["CHARACTERIZE"] == "print"
      puts "\n    [ #{zone.inspect}, :#{run} ] => {"
      actual.each { |key, value| puts "      #{key}: #{value.inspect}," }
      puts "    },"
    end

    EXPECTED.fetch([ zone, run ]).each do |key, expected|
      assert_equal expected, actual.fetch(key), "#{key} changed for #{zone} (#{run})"
    end
    assert_equal EXPECTED.fetch([ zone, run ]).keys.sort, actual.keys.sort
  end

  def seed(zone, days)
    create_user(timezone: zone)
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_synthetic")
    Rake::Task["dev:seed_synthetic"].reenable
    with_env("DAYS" => days.to_s, "QUIET" => "1", "TZ" => nil, "THERAPY" => nil, "AID" => nil,
             "SCENARIO" => nil, "RESET" => nil) do
      Rake::Task["dev:seed_synthetic"].invoke
    end
    Current.user = User.sole_user
  end

  def digests(zone)
    user = Current.user
    dates = DayStat.chronological.pluck(:day)
    window = Window.new(start_date: dates.first, days: dates.length, today: Current.today)
    changes, ordinary = dates.partition { CLOCK_CHANGES.fetch(zone).include?(it) }
    # A pin over nothing pins nothing: the run must hold its clock change,
    # and the rules must have something to say about it.
    assert_equal 1, changes.length, "the #{zone} seed misses its clock change"
    assert_not_empty insight_candidates(window, user), "no rule fired, so none is pinned"

    {
      today: digest(Current.today),
      filing: digest([ GlucoseReading.order(:source_uid).pluck(:source_uid, :day),
                       Treatment.order(:source_uid).pluck(:source_uid, :day),
                       OnBoardSample.order(:source_uid).pluck(:source_uid, :day) ]),
      day_stats: digest(DayStat.chronological.map { it.attributes.except("id", "created_at", "updated_at") }),
      day_length: digest(dates.map { Diaberry::DayLength.minutes(it, zone) }),
      minutes_elapsed: digest(dates.map { DayStat.minutes_elapsed(it, zone) }),
      charts_ordinary: digest(ordinary.map { day_charts(it, user) }),
      charts_clock_change: digest(changes.map { day_charts(it, user) }),
      slots: digest([ Glucose::Slots::HALF_HOUR, Glucose::Slots::QUARTER_HOUR ].map do |size|
        Glucose::Slots.for(dates, slot_minutes: size).slots.map { [ it.count, it.percentiles ] }
      end),
      candidates: digest(insight_candidates(window, user)),
      patterns: digest(Patterns::Preview.new(window, user: user).to_s),
      report: digest(report_numbers(window))
    }
  end

  def day_charts(day, user)
    readings = GlucoseReading.on(day).chronological.to_a
    treatments = Treatment.on(day).chronological.to_a
    trace = Charts::DayTrace.new(readings, low: user.low_mgdl, high: user.high_mgdl, units: user.units)
    [ trace.points.map(&:to_h),
      Charts::BolusBars.new(treatments).samples,
      Charts::BasalPath.new(day, temp_basals: treatments.select { it.kind == "temp_basal" }).samples,
      readings.map(&:minute_of_day), treatments.map(&:minute_of_day) ]
  end

  def insight_candidates(window, user)
    context = Insights::Context.new(
      window: window, dates: window.to_a, stats: DayStat.between(window.start_date, window.end_date).to_a,
      low: user.low_mgdl, high: user.high_mgdl, units: user.units)
    Insights::Engine.new(context).candidates.map { [ it.rule.to_s, it.rank, it.title, it.body ] }
  end

  def report_numbers(window)
    report = Report.new(title: "Report", period_start: window.start_date, period_end: window.end_date,
                        sections: Report::PRESETS["me"])
    document = Reports::Document.new(report)
    [ document.identity_rows, document.range_bands, document.metric_tiles, document.insulin_rows,
      document.readings.map { it.slice(:minute, :day, :value) },
      document.agp.median_line, document.agp.outer_band,
      document.profiles.map { |profile| profile.segments.map { [ it.kind, it.points ] } },
      document.day_pages.map { [ it.date, it.trace.points.map(&:to_h), it.basal.samples ] },
      (0...document.window.length).map { document.basal_profile_for(window.start_date + it)&.id },
      document.insights.map { [ it.title, it.body ] } ]
  end

  def digest(value) = Digest::SHA256.hexdigest(JSON.generate(plain(value)))[0, 16]

  # Floats rounded to six places: the digest pins behaviour, not the last bit
  # a different libm might produce on the CI runner.
  def plain(value)
    case value
    when Float then value.round(6)
    when Hash then value.to_h { |key, inner| [ key.to_s, plain(inner) ] }.sort.to_h
    when Array then value.map { plain(it) }
    when Date, Time, ActiveSupport::TimeWithZone then value.iso8601
    else value
    end
  end
end
