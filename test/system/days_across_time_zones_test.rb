require "application_system_test_case"

# The day view on days the clock changed (SPEC §8.3): a flight that makes a
# 30-hour day, a date the clock jumped over, a whole day away, and the diary's
# plane. Every one of them needs a trip, and trips cannot be entered in the app
# yet, so each is written straight into `zone_periods` and re-filed the way a
# save will.
class DaysAcrossTimeZonesTest < ApplicationSystemTestCase
  setup do
    @user = create_user(timezone: "Europe/Oslo")
    Current.user = @user
    run_seed("DAYS" => "14")
    already_on_a_phone
    sign_in_through_recovery
  end

  # Oslo to New York, landing 20:00 there on `@landed`: 02:00 the next day in
  # Oslo, whose clock had already reached it. That date holds until New York
  # catches up, then runs to New York's midnight — six hours longer than a
  # day. Its ticks after the landing read the evening before, marked −1.
  test "a flight west draws its day at its real length, and says so on the marker" do
    @landed = Current.today - 6
    zone = ActiveSupport::TimeZone["America/New_York"]
    trip!("America/New_York", from: zone.parse("#{@landed} 20:00"),
                              to: ActiveSupport::TimeZone["Europe/Oslo"].parse("#{Current.today - 2} 00:00"))
    day = @landed + 1

    visit day_path(day)

    assert_selector ".day-ticks__sup", text: "−1"
    assert_no_selector ".chart-block[data-chart=glucose] .chart-hours"
    take_screenshot if ENV["SHOTS"]

    find(".day-jump__disc").hover
    within ".chart-tip--jump" do
      assert_text "TRAVEL"
      assert_text "New York time from here"
      assert_text "back 6 h"
      assert_text "30 hours"
      assert_text "Before"
      assert_text "Oslo time"
    end
    take_screenshot if ENV["SHOTS"]

    # Past the marker the clock was on the date before, and the card says so.
    hover_at(".chart--glucose", 0.1)
    assert_selector ".chart-tip--glucose [data-chart-tip-time]", text: "· #{@landed.day} #{@landed.strftime('%b')}"
  end

  # Pago Pago to Apia at the start of a date in Apia: Pago Pago's clock had
  # just reached the date before it, and never reached that one at all.
  test "a date the clock jumped over says so, and steps to either side" do
    skipped = Current.today - 5
    trip!("Pacific/Pago_Pago", from: ActiveSupport::TimeZone["Pacific/Pago_Pago"].parse("#{skipped - 4} 15:00"),
                               to: ActiveSupport::TimeZone["Pacific/Apia"].parse("#{skipped + 1} 00:00"))
    trip!("Pacific/Apia", from: ActiveSupport::TimeZone["Pacific/Apia"].parse("#{skipped + 1} 00:00"),
                          to: ActiveSupport::TimeZone["Europe/Oslo"].parse("#{Current.today - 1} 00:00"))

    visit day_path(skipped)

    label = ->(date) { "#{date.day} #{date.strftime('%b')}" }
    assert_text "You skipped #{label.(skipped)}"
    assert_text "straight to #{label.(skipped + 1)}"
    assert_no_selector ".chart--glucose"
    take_screenshot if ENV["SHOTS"]

    click_on "#{label.(skipped + 1)} ›"
    assert_selector ".chart--glucose"
    assert_current_path day_path(skipped + 1), ignore_query: true
  end

  test "a whole day away wears its city, and the diary marks the flights" do
    arrived = Current.today - 9
    trip!("Asia/Tokyo", from: ActiveSupport::TimeZone["Asia/Tokyo"].parse("#{arrived} 00:00"),
                        to: ActiveSupport::TimeZone["Europe/Oslo"].parse("#{Current.today - 3} 00:00"))

    visit day_path(arrived + 2)
    assert_selector ".day-pill[title='You were in Tokyo this day. Times are Tokyo time.']", text: "Tokyo time"
    assert_selector ".chart-block[data-chart=glucose] .chart-hours", text: "12 am"
    take_screenshot if ENV["SHOTS"]

    visit day_path(arrived - 1)
    assert_no_selector ".day-pill"
    assert_selector ".day-jump"

    visit diary_path(length: 14)
    assert_selector ".day-cell__flight[title='Flew to Tokyo']"
    assert_selector ".day-cell__flight[title='Flew home to Oslo']"
    take_screenshot if ENV["SHOTS"]
  end

  # The two days a year everyone has: Oslo springs forward at 02:00 and falls
  # back at 03:00. They used to squeeze into 24 hours; now they are 23 and 25
  # hours long, and the marker says why.
  test "the clock-change days draw at 23 and 25 hours, with their marker" do
    spring = Date.new(2026, 3, 29)
    autumn = Date.new(2026, 10, 25)
    [ spring, autumn ].each { flat_day(it) }

    visit day_path(spring)
    assert_selector ".day-jump[aria-label='Summer time starts, 2:00 am became 3:00 am']"
    assert_selector ".day-ticks__label", text: "4 am"
    assert_no_selector ".day-ticks__sup"
    find(".day-jump__disc").hover
    within(".chart-tip--jump") { assert_text "forward 1 h" and assert_text "23 hours" }
    take_screenshot if ENV["SHOTS"]

    # Halfway through 23 hours is 11:30 elapsed, and the wall clock, an hour
    # ahead after 02:00, says half past noon.
    hover_at(".chart--glucose", 0.5)
    assert_selector ".chart-tip--glucose [data-chart-tip-time]", text: /\A12:[23]\d pm\z/

    visit day_path(autumn)
    assert_selector ".day-jump[aria-label='Summer time ends, 3:00 am became 2:00 am']"
    find(".day-jump__disc").hover
    within(".chart-tip--jump") { assert_text "back 1 h" and assert_text "25 hours" }
  end

  private

  # A reading every five minutes from the date's first moment to its last,
  # all in range: enough to draw, nothing to distract.
  def flat_day(date)
    first, last = Current.zones.bounds(date)
    GlucoseReading.import((first.to_i...last.to_i).step(300).map do |epoch|
      at = Time.at(epoch).utc
      { measured_at: at, value_mgdl: 110, source_uid: "flat-#{epoch}", day: Current.zones.day_of(at) }
    end)
    DayStat.recompute(date, user: @user)
  end

  def trip!(zone, from:, to:)
    period = ZonePeriod.create!(kind: "trip", zone: zone, city: ZonePeriod.city_for(zone),
                                starts_at: from, ends_at: to)
    Zones::Refile.new(period.starts_at, period.ends_at, user: @user).run
  end

  def run_seed(env)
    require "rake"
    Rails.application.load_tasks unless Rake::Task.task_defined?("dev:seed_synthetic")
    Rake::Task["dev:seed_synthetic"].reenable
    with_env({ "QUIET" => "1", "TZ" => nil, "THERAPY" => nil, "AID" => nil, "TRIP" => nil,
               "RESET" => nil, "SCENARIO" => nil }.merge(env)) do
      Rake::Task["dev:seed_synthetic"].invoke
    end
  end

  # A fraction of the way across the plot, past the gutter.
  def hover_at(selector, fraction)
    plot = find(selector)
    width = plot.native.rect.width
    x = (Charts::DayGeometry::GUTTER + fraction * Charts::DayGeometry::PLOT_WIDTH) / Charts::DayGeometry::WIDTH * width
    page.driver.browser.action.move_to(plot.native, (x - width / 2).round, 0).perform
  end
end
