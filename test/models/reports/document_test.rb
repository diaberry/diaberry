require "test_helper"

class Reports::DocumentTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)

  setup do
    @user = create_user(timezone: "UTC")
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  def seed(day, values_by_minute)
    midnight = day.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import(values_by_minute.map { |minute, value|
      { measured_at: midnight + minute.minutes, value_mgdl: value,
        source_uid: "d-#{day}-#{minute}", day: day }
    })
    DayStat.recompute(day, user: @user)
  end

  def document(days: 14, sections: { "daily" => true, "trends" => true })
    report = Report.create!(title: "Test", preset: "custom",
                            period_start: TODAY - (days - 1), period_end: TODAY,
                            sections: Report::SECTION_KEYS.index_with { sections[it] || false })
    Reports::Document.new(report, user: @user)
  end

  test "readings are localized, grouped by day, and loaded once for everything" do
    seed(TODAY - 1, { 480 => 120, 900 => 160 })
    seed(TODAY - 2, { 480 => 200 })

    doc = document
    assert_equal 3, doc.readings.length
    assert_equal [ 480, 900 ], doc.readings_by_day[TODAY - 1].map { it[:minute] }

    # The insights context runs on the same array — not a second scan.
    queries = []
    subscription = ActiveSupport::Notifications.subscribe("sql.active_record") do |*, payload|
      queries << payload[:sql] if payload[:sql].to_s.include?("glucose_readings")
    end
    doc.insights
    ActiveSupport::Notifications.unsubscribe(subscription)
    assert_empty queries, "insights re-queried glucose_readings"
  end

  test "day pages run newest first and skip days without readings" do
    seed(TODAY - 1, { 480 => 120 })
    seed(TODAY - 5, { 480 => 140 })

    dates = document.day_pages.map(&:date)
    assert_equal [ TODAY - 1, TODAY - 5 ], dates
  end

  test "each day page draws the basal profile in force on its own day" do
    seed(TODAY - 1, { 480 => 120 })
    seed(TODAY - 5, { 480 => 140 })
    old = BasalProfile.create!(starts_at: (TODAY - 30).in_time_zone("UTC"), source_uid: "old",
                               schedule: [ { "minutes" => 0, "rate" => 1.0 } ])
    new = BasalProfile.create!(starts_at: (TODAY - 3).in_time_zone("UTC"), source_uid: "new",
                               schedule: [ { "minutes" => 0, "rate" => 2.0 } ])

    doc = document
    assert_equal new, doc.basal_profile_for(TODAY - 1)
    assert_equal old, doc.basal_profile_for(TODAY - 5)
    assert_in_delta 48.0, doc.day_pages.first.basal.total_units, 0.001
    assert_in_delta 24.0, doc.day_pages.last.basal.total_units, 0.001
  end

  test "sensor active is over every day of the period, the consensus metric's own" do
    full_day = (0...1440).step(5).to_h { [ it, 120 ] }
    seed(TODAY - 30, full_day)                  # the account began before the period
    [ TODAY - 1, TODAY - 2, TODAY - 3 ].each { seed(it, full_day) }

    doc = document
    tile = doc.metric_tiles.find { it[:label] == "Sensor active" }

    # three days of the fourteen, today not yet in, so three of thirteen
    assert_equal "23", tile[:value]
    assert_not tile[:met], "the goal is 70% or more of the period"
    assert_equal "23%", doc.identity_rows.find { it[:label] == "Sensor wear" }[:value]
  end

  test "range bands and metric tiles carry honest met flags" do
    seed(TODAY - 1, { 0 => 120, 60 => 130, 120 => 140 }) # all in range

    doc = document
    target = doc.range_bands.find { it[:key] == :target }
    assert_equal 100, target[:percent]
    assert target[:met]

    average = doc.metric_tiles.find { it[:label] == "Average glucose" }
    assert average[:met], "an average of 130 mg/dL meets the < 154 goal"
  end
end
