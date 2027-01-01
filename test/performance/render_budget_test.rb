require "test_helper"

# Five years of CGM data is roughly half a million readings. Every screen has
# to stay fast with that on disk, which is the whole reason `day_stats` exists
# (SPEC §11). Slow to set up, so it runs when PERF is set — nightly in CI.
class RenderBudgetTest < ActionDispatch::IntegrationTest
  YEARS = 5
  DAYS = YEARS * 365
  INTERVAL_MIN = 5
  READINGS_PER_DAY = 1440 / INTERVAL_MIN

  RENDER_BUDGET = 0.5.seconds
  QUERY_BUDGET = 50

  # Patterns at three months keeps a budget of its own. It runs fifteen
  # rules and the period's readings are ~200 ms of it at ninety days, for the
  # sparklines and every per-day rule; the windows a person actually opens are
  # a fraction of that and are held to the general budget below.
  #
  # These are wall-clock on a slow shared runner, where every number is about
  # twice what it is on a developer's machine, so the headroom is deliberate: a
  # budget is here to catch a regression, not to certify a millisecond. At the
  # time of writing: fortnight 116 ms, month 175 ms, three months 408 ms.
  #
  # 900 ms rather than the general 500 is a decision, not a drift
  # (2026-09-05): SPEC §11.7 records it and says why.
  PATTERNS_QUARTER_BUDGET = 0.9.seconds

  setup do
    skip "set PERF=1 to run the render budgets" unless ENV["PERF"].present?

    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    Tag.seed_library!
    seed_five_years
  end

  test "the diary renders a fortnight inside the budget with five years on disk" do
    assert_operator GlucoseReading.count, :>=, 500_000

    elapsed, queries = measure { get diary_path }

    assert_response :success
    assert_operator elapsed, :<, RENDER_BUDGET, "diary took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<, QUERY_BUDGET, "diary ran #{queries} queries"
    puts "  diary (14 days): #{(elapsed * 1000).round} ms, #{queries} queries"
  end

  test "the diary renders a ninety-day window inside the budget" do
    elapsed, queries = measure { get diary_path(length: 90) }

    assert_response :success
    assert_operator elapsed, :<, RENDER_BUDGET, "diary took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<, QUERY_BUDGET, "diary ran #{queries} queries"
    puts "  diary (90 days): #{(elapsed * 1000).round} ms, #{queries} queries"
  end

  test "a single day renders inside the budget" do
    elapsed, queries = measure { get day_path(Current.today - 400) }

    assert_response :success
    assert_operator elapsed, :<, RENDER_BUDGET, "the day took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<, QUERY_BUDGET, "the day ran #{queries} queries"
    puts "  one day: #{(elapsed * 1000).round} ms, #{queries} queries"
  end

  # Patterns is the only routine screen that reads raw rows — 26k of them at
  # ninety days. SPEC §11.7 names it, so it is measured.
  test "patterns renders every offered window inside the budget" do
    # The two a person opens by default, and the one that costs the most.
    [ 14, 30 ].each do |days|
      elapsed, queries = measure { get patterns_path(length: days) }

      assert_response :success
      assert_operator elapsed, :<, RENDER_BUDGET,
                      "patterns at #{days} days took #{(elapsed * 1000).round} ms"
      assert_operator queries, :<, QUERY_BUDGET, "patterns ran #{queries} queries"
      puts "  patterns (#{days} days): #{(elapsed * 1000).round} ms, #{queries} queries"
    end

    elapsed, queries = measure { get patterns_path(length: 90) }

    assert_response :success
    assert_operator elapsed, :<, PATTERNS_QUARTER_BUDGET,
                    "patterns at 90 days took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<, QUERY_BUDGET, "patterns ran #{queries} queries"
    puts "  patterns (90 days): #{(elapsed * 1000).round} ms, #{queries} queries"

    elapsed, queries = measure { get patterns_path(length: 90, more: 1) }

    assert_response :success
    assert_operator elapsed, :<, PATTERNS_QUARTER_BUDGET,
                    "patterns at 90 days with every row open took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<, QUERY_BUDGET, "patterns ran #{queries} queries"
    puts "  patterns (90 days, see more): #{(elapsed * 1000).round} ms, #{queries} queries"
  end

  # Time machine is the one screen that reads all of history, as sums over
  # `day_stats` (SPEC §8.4.8, §11). It comes on top of Patterns, so its budget
  # is its own: 100 ms is the target on the machine it was written on, and twice
  # that is allowed here. The size is what ten years of days may weigh on the
  # wire.
  TIME_MACHINE_BUDGET = 0.2.seconds
  # Signing in, the setup gate and the zones are four; a Carbs switch nobody has
  # touched is one more, read from the last fortnight of `day_stats`; then the
  # page is one grouped query and an open month two.
  TIME_MACHINE_QUERY_BUDGET = 7
  TIME_MACHINE_BYTES = 60.kilobytes

  test "time machine renders five years inside the budget, and ten years stay small" do
    frame = { "Turbo-Frame" => "time-machine-view" }
    get time_machine_path, headers: frame # so that compiling is not what is timed
    # A test keeps its queries' answers from one request to the next; the server
    # does not.
    ActiveRecord::Base.connection.clear_query_cache

    elapsed, queries = measure { get time_machine_path, headers: frame }

    assert_response :success
    assert_operator elapsed, :<, TIME_MACHINE_BUDGET, "time machine took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<=, TIME_MACHINE_QUERY_BUDGET, "time machine ran #{queries} queries"
    puts "  time machine (5 years): #{(elapsed * 1000).round} ms, #{queries} queries"

    month = (Current.today << 14).strftime("%Y-%m")
    ActiveRecord::Base.connection.clear_query_cache
    elapsed, queries = measure { get time_machine_month_path(month), headers: { "Turbo-Frame" => "time-machine-month" } }

    assert_response :success
    assert_operator elapsed, :<, TIME_MACHINE_BUDGET, "one month took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<=, TIME_MACHINE_QUERY_BUDGET, "one month ran #{queries} queries"
    puts "  time machine (one month): #{(elapsed * 1000).round} ms, #{queries} queries"

    DayStat.all.map { it.attributes.except("id").merge("day" => it.day - DAYS) }
           .each_slice(500) { DayStat.insert_all(it) }
    get time_machine_path, headers: frame

    assert_response :success
    bytes = ActiveSupport::Gzip.compress(response.body).bytesize
    assert_operator bytes, :<=, TIME_MACHINE_BYTES, "ten years weigh #{bytes} bytes"
    puts "  time machine (10 years): #{response.body.bytesize / 1024} KB, #{bytes / 1024} KB gzipped"
  end

  # The heaviest page in the app: a month of day pages, each with three charts,
  # plus the AGP over the window. This is where per-day queries would hide.
  test "a full 31-day daily report renders inside the budget" do
    report = Report.create!(title: "My full record", preset: "me", period_start: Current.today - 30,
                            period_end: Current.today,
                            sections: { "ident" => false, "agp" => true, "basics" => true,
                                        "daily" => true, "trends" => true, "visit" => false })

    elapsed, queries = measure { get report_path(report) }

    assert_response :success
    assert_operator elapsed, :<, 2 * RENDER_BUDGET, "the report took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<, QUERY_BUDGET, "the report ran #{queries} queries"
    puts "  daily report (31 days): #{(elapsed * 1000).round} ms, #{queries} queries"
  end

  # The one thing that runs without a person waiting for it, so it gets its own
  # budget: ten experiments of mixed lengths, decided in one pass (SPEC §10,
  # §12). A bootstrap is 2,000 resamples, and per-run `day_stats` queries are
  # what would hide here.
  JOB_BUDGET = 1.second
  # Per experiment, not in total: each one is a `day_stats` read, a collision
  # check and an `update!` — and an `update!` is three statements, so ten runs
  # cannot fit in twelve queries in total. What this guards is the
  # thing that would actually hurt: a query per **day** of a run. Ninety days
  # done wrong is ninety queries, and this floor is eight.
  JOB_QUERIES_PER_EXPERIMENT = 8
  JOB_EXPERIMENTS = 10

  test "the verdict job decides ten experiments inside the budget" do
    [ 14, 30, 90 ].cycle.first(JOB_EXPERIMENTS).each_with_index do |days, i|
      Experiment.create!(text: "run #{i}", window: "nights", days: days,
                         started_on: Current.today - days, state: "running", source: "manual")
    end

    elapsed, queries = measure { ExperimentVerdictJob.perform_now }

    assert_equal JOB_EXPERIMENTS, Experiment.with_verdict.count, "every ready run was decided"
    assert_operator elapsed, :<, JOB_BUDGET, "the job took #{(elapsed * 1000).round} ms"
    assert_operator queries, :<=, JOB_QUERIES_PER_EXPERIMENT * JOB_EXPERIMENTS,
                    "the job ran #{queries} queries: that is per day of a run, not per run"
    puts "  verdict job (#{JOB_EXPERIMENTS} experiments): #{(elapsed * 1000).round} ms, " \
         "#{queries} queries"
  end

  private

  def measure
    queries = 0
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries += 1 unless payload[:name].to_s.include?("SCHEMA") || payload[:cached]
    end
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    yield
    elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    ActiveSupport::Notifications.unsubscribe(subscription)
    [ elapsed, queries ]
  end

  # A believable day shape, repeated: three meal rises over a flat baseline.
  def seed_five_years
    today = Current.today
    shape = Array.new(READINGS_PER_DAY) do |i|
      minute = i * INTERVAL_MIN
      base = 120 + 25 * Math.sin(minute / 1440.0 * 2 * Math::PI - 1.1)
      [ 455, 760, 1115 ].each do |meal|
        delta = minute - meal
        base += 70 * Math.exp(-(((delta - 62) / 64.0)**2)) if delta.between?(-15, 270)
      end
      base.round
    end

    day_stats = []
    hourly_cache = {}
    (0...DAYS).each_slice(60) do |slice|
      readings = []
      treatments = []
      slice.each do |back|
        date = today - back
        midnight = date.in_time_zone("UTC").beginning_of_day
        jitter = (back % 11) - 5
        values = shape.map { (it + jitter * 4).clamp(45, 340) }

        values.each_with_index do |value, i|
          readings << { measured_at: midnight + (i * INTERVAL_MIN).minutes, value_mgdl: value,
                        trend: nil, source_uid: "p-#{date}-#{i}", day: date }
        end
        # Three logged meals a day, each with its bolus ten minutes in front of
        # it. The old seed wrote one carb-less bolus, so `Context#meals` was
        # empty and every rule with a meal lever bailed on its first line —
        # which is how two of them reached 30 seconds each on real data
        # without this budget noticing (SPEC §12).
        [ [ 455, 45 ], [ 760, 65 ], [ 1115, 70 ] ].each do |minute, grams|
          treatments << { occurred_at: midnight + (minute - 10).minutes, day: date,
                          kind: "bolus", insulin: (grams / 10.5).round(1), carbs: nil,
                          rate: nil, duration_min: nil, automatic: false,
                          label: "Meal Bolus", source_uid: "pb-#{date}-#{minute}", raw: nil }
          treatments << { occurred_at: midnight + minute.minutes, day: date, kind: "carbs",
                          insulin: nil, carbs: grams.to_f, rate: nil, duration_min: nil,
                          automatic: false, label: "Carb Correction",
                          source_uid: "pc-#{date}-#{minute}", raw: nil }
        end
        treatments << { occurred_at: midnight, day: date, kind: "temp_basal", insulin: nil,
                        carbs: nil, rate: 0.85, duration_min: 1440.0, automatic: true,
                        label: "Automated basal", source_uid: "pt-#{date}", raw: nil }

        stats = Glucose::Stats.new(values, low: @user.low_mgdl, high: @user.high_mgdl)
        # The shape is the same every day but for the jitter, and the readings
        # sit at the same UTC minutes, so eleven vectors cover 1,825 days.
        hourly = hourly_cache[jitter] ||= DayStat.hourly_from(
          values.each_with_index.map { |value, i| [ midnight + (i * INTERVAL_MIN).minutes, value ] },
          low: @user.low_mgdl, high: @user.high_mgdl, zones: "UTC")
        day_stats << {
          day: date, readings_count: values.length, expected_count: READINGS_PER_DAY,
          avg_mgdl: stats.average_mgdl, sd_mgdl: stats.sd_mgdl,
          min_mgdl: stats.min_mgdl, max_mgdl: stats.max_mgdl,
          pct_vlow: stats.pct(:vlow), pct_low: stats.pct(:low), pct_target: stats.pct(:target),
          pct_high: stats.pct(:high), pct_vhigh: stats.pct(:vhigh),
          bolus_units: 6.0, basal_units: 20.4, carbs_g: 140.0, auto_pct: 100.0,
          sensor_pct: 100.0, range_low_mgdl: @user.low_mgdl, range_high_mgdl: @user.high_mgdl,
          hourly: hourly, created_at: Time.current, updated_at: Time.current
        }
      end
      GlucoseReading.insert_all(readings)
      Treatment.insert_all(treatments)
    end
    day_stats.each_slice(500) { DayStat.insert_all(it) }
    seed_on_board_for(today - 401, today - 400)
    # And across the patterns window, because five rules ask what the loop had
    # on board when their logged lever cannot fire (SPEC §9). With no samples
    # here they all bailed on their first line and this budget covered none of
    # them — the same hole that hid two thirty-second rules.
    seed_on_board_for(*((today - 89)..today).to_a)
  end

  # The loop's own samples, at the cadence a real one uploads them: two
  # documents per five-minute cycle, ~551 a day
  # (lib/reference/NIGHTSCOUT-DATA.md §4). Only around the day the budget is
  # measured on — the lane reads one day plus the tail of the one before, never
  # more, so seeding five years of them would measure the seed rather than the
  # query (SPEC §11.2).
  def seed_on_board_for(*dates)
    rows = dates.flat_map do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      (0...288).flat_map do |i|
        minute = i * INTERVAL_MIN
        iob = minute.between?(180, 300) ? -0.45 : 1.4 + Math.sin(minute / 180.0)
        [ 0, 4 ].map do |offset|
          { sampled_at: midnight + minute.minutes + offset.seconds, day: date,
            iob: iob.round(3), basal_iob: -0.2, bolus_iob: 1.6, cob: 12.0,
            device: "Trio", source_uid: "ps-#{date}-#{minute}-#{offset}",
            created_at: Time.current, updated_at: Time.current }
        end
      end
    end
    rows.each_slice(1000) { OnBoardSample.insert_all(it) }
  end
end
