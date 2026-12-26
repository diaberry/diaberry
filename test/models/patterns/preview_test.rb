require "test_helper"

# `bin/rails patterns:preview` prints the tab as text, so real data can be read
# before anyone else reads it (SPEC §8.4). What matters is that it builds what
# the controller builds — a second opinion about the numbers would be worse
# than no preview at all.
class Patterns::PreviewTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)
  LOW = 70.0
  HIGH = 180.0

  setup do
    @user = create_user(timezone: "UTC", low_mgdl: LOW, high_mgdl: HIGH)
    Current.user = @user
    travel_to Time.utc(2026, 8, 21, 12)
  end

  teardown { travel_back }

  def seed(dates, shape)
    dates.each do |date|
      midnight = date.in_time_zone("UTC").beginning_of_day
      GlucoseReading.import(shape.map { |minute, value|
        { measured_at: midnight + minute.minutes, value_mgdl: value,
          source_uid: "r-#{date}-#{minute}", day: date }
      })
      DayStat.recompute(date, user: @user)
    end
  end

  def flat(value, every: 30) = (0...1440).step(every).to_h { [ it, value ] }
  def days_back(count) = (0...count).map { TODAY - it }

  def preview(length: 14)
    Patterns::Preview.new(Patterns::Preview.window_for(length: length, today: TODAY),
                          user: @user).to_s
  end

  test "it prints the period, the card, the patterns and the experiments" do
    seed(days_back(28), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))
    Experiment.create!(text: "lowering my overnight basal", window: "nights", days: 14,
                       started_on: TODAY - 5, source: "manual")

    text = preview

    assert_includes text, "Last 2 weeks"
    assert_includes text, "#{TODAY - 13} to #{TODAY}"
    assert_includes text, "What's true right now"
    assert_includes text, "What I'm trying"
    assert_includes text, "lowering my overnight basal"
    assert_includes text, "Day 6 of 14"
  end

  test "the card it prints is the card the page would show" do
    seed(days_back(28), flat(120))
    # The same four lows in the period before, so no number has an arrow on it.
    seed(days_back(4) + days_back(4).map { it - 14 }, flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    window = Patterns::Preview.window_for(length: 14, today: TODAY)
    stats = DayStat.between(window.start_date, window.end_date).to_a
    before = DayStat.between(window.previous.start_date, window.previous.end_date).to_a
    tldr = Insights::Tldr.new(
      Insights::Context.new(window: window, dates: window.to_a, stats: stats,
                            low: LOW, high: HIGH, units: @user.units, zones: "UTC",
                            previous: Glucose::Aggregate.new(before, days: 14),
                            previous_stats: before))

    text = preview

    assert_includes text, tldr.pill.upcase
    assert_includes text, tldr.headline
    assert_includes text, tldr.facts
    assert_includes text, tldr.parts.map { "#{it.value} #{it.label}" }.join(" · ")
  end

  test "the notes line is printed between the headline and the grey line, when there is one" do
    seed(days_back(28), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    assert_not_includes preview, "This period includes"

    ZonePeriod.create!(kind: "trip", zone: "Europe/London", city: "London",
                       starts_at: Time.utc(2026, 8, 10, 8), ends_at: Time.utc(2026, 8, 14, 20))
    text = preview

    lines = text.lines.map(&:chomp)
    at = lines.index("  This period includes a trip to London (10–14 Aug).")

    assert at, "the line is printed, indented like the rest of the card"
    assert_match(/the 2 weeks before/, lines[at - 1], "directly under the headline")
  end

  test "the days behind a pattern are printed under it, with its counterweight" do
    seed(days_back(28), flat(120))
    seed(days_back(9), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))

    text = preview

    assert_includes text, "LOWS OF 15 MINUTES OR MORE, OR UNDER 3.0 MMOL/L"
    assert_includes text, "Low at 2:30 am."
    assert_includes text, "6 more", "three shown, the rest counted"
    assert_includes text, "nights had nothing under 3.9 mmol/L."
  end

  test "an ignored pattern is not printed, the way it is not shown" do
    seed(days_back(28), flat(120))
    seed(days_back(4), flat(120).merge({ 150 => 55, 155 => 55, 160 => 55 }))
    assert_includes preview, "you went under 3.9"

    PatternMute.ignore!("low_days")

    assert_not_includes preview, "you went under 3.9"
  end

  test "a period with nothing in it says so rather than printing zeroes" do
    text = preview

    assert_includes text, "(no readings in this period)"
    assert_includes text, "(nothing running)"
  end

  test "a length picks the window, and an unknown one falls back" do
    seed(days_back(92), flat(120))

    assert_includes preview(length: 90), "Last 3 months"
    assert_includes preview(length: 45), "Last 2 weeks"
  end

  test "a decided run prints its badge and its line" do
    seed(days_back(28), flat(120))
    Experiment.create!(text: "a walk after dinner", window: "evenings", days: 14,
                       started_on: TODAY - 20, source: "manual",
                       verdict: "working", decided_on: TODAY - 6,
                       verdict_data: { "verdict" => "working", "before_pct" => 71.0,
                                       "since_pct" => 84.0, "delta" => 13.0,
                                       "ci_low" => 11.0, "ci_high" => 15.0,
                                       "ahead_pct" => 99, "before_days" => 14,
                                       "since_days" => 14, "coverage_before" => 100,
                                       "coverage_since" => 100 })

    text = preview

    assert_includes text, "[IT WORKED] a walk after dinner"
    assert_includes text, "Time in range in your evenings went from 71% to 84% over two weeks."
  end

  test "it reads and writes nothing" do
    seed(days_back(28), flat(120))
    Experiment.create!(text: "x", window: "all", days: 14, started_on: TODAY - 20,
                       source: "manual", verdict: "flat", decided_on: TODAY - 6,
                       verdict_data: { "verdict" => "flat", "before_pct" => 71.0,
                                       "since_pct" => 71.5, "delta" => 0.5 })
    was = [ @user.patterns_seen_at, Experiment.sole.seen_at ]

    preview

    assert_equal was, [ @user.reload.patterns_seen_at, Experiment.sole.reload.seen_at ],
                 "reading real data must not mark anything as read"
  end
end
