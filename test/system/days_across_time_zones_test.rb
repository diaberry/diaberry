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

  # The phone's frame on days the clock did something (SPEC §8.3.7): the chip and
  # the title name the day's own date, the trip pill sits under the title rather
  # than beside it, and nothing runs off the card.
  test "on a phone a whole day away keeps its pill under the title" do
    arrived = Current.today - 9
    trip!("Asia/Tokyo", from: ActiveSupport::TimeZone["Asia/Tokyo"].parse("#{arrived} 00:00"),
                        to: ActiveSupport::TimeZone["Europe/Oslo"].parse("#{Current.today - 3} 00:00"))
    day = arrived + 2
    resize_to PHONE

    visit day_path(day)

    assert_selector ".day-bar__chip", text: day.strftime("%b %-d"), visible: true
    assert_selector ".day__title--short", text: day.strftime("%A"), visible: true
    assert_selector ".day-pill", text: "Tokyo time", visible: true
    box = page.evaluate_script(<<~JS)
      (() => {
        const title = document.querySelector('.day__title--short').getBoundingClientRect()
        const pill = document.querySelector('.day-pill').getBoundingClientRect()
        return { titleBottom: title.bottom, titleLeft: title.left, pillTop: pill.top, pillLeft: pill.left }
      })()
    JS
    assert_operator box["pillTop"], :>=, box["titleBottom"] - 1, "the pill should sit under the title"
    assert_in_delta box["titleLeft"], box["pillLeft"], 1, "and read from the left with it"
    assert_nothing_overflows
  end

  # No readings and no charts, but the same frame: the pager steps to the dates
  # either side, and the two buttons in the body are a thumb tall.
  test "on a phone the skipped date keeps the frame, and its steps are thumb-sized" do
    skipped = Current.today - 5
    trip!("Pacific/Pago_Pago", from: ActiveSupport::TimeZone["Pacific/Pago_Pago"].parse("#{skipped - 4} 15:00"),
                               to: ActiveSupport::TimeZone["Pacific/Apia"].parse("#{skipped + 1} 00:00"))
    trip!("Pacific/Apia", from: ActiveSupport::TimeZone["Pacific/Apia"].parse("#{skipped + 1} 00:00"),
                          to: ActiveSupport::TimeZone["Europe/Oslo"].parse("#{Current.today - 1} 00:00"))
    resize_to PHONE

    visit day_path(skipped)

    assert_text "You skipped #{skipped.day} #{skipped.strftime('%b')}"
    assert_selector ".day-bar__chip", text: skipped.strftime("%b %-d"), visible: true
    assert_selector ".day__title--short", text: skipped.strftime("%A"), visible: true
    heights = page.evaluate_script(
      "Array.from(document.querySelectorAll('.zero-day__step')).map((el) => Math.round(el.getBoundingClientRect().height))"
    )
    assert_equal 2, heights.length
    assert heights.all? { it >= 44 }, "the steps should be thumb-sized, got #{heights}"
    assert_nothing_overflows

    find(".day__pager a[aria-label='The day after']").click
    assert_current_path day_path(skipped + 1), ignore_query: true
  end

  test "on a phone a day with 23 hours has the same frame" do
    spring = Date.new(2026, 3, 29)
    flat_day(spring)
    resize_to PHONE

    visit day_path(spring)

    assert_selector ".day-bar__chip", text: /\AMar 29/, visible: true
    assert_selector ".day__title--short", text: "Sunday", visible: true
    assert_selector ".phone-jump[aria-label='Summer time starts, 2:00 am became 3:00 am']", visible: :all
    assert_nothing_overflows
  end

  # ---- the phone's drawing on days the clock did something (SPEC §8.3.7) ------

  # Every position is an elapsed minute on the day's real length, today or not.
  test "on a phone the clocks going forward is a 23-hour day, whole, with its badge and its ticks" do
    spring = Date.new(2026, 3, 29)
    flat_day(spring)
    resize_to PHONE

    visit day_path(spring)

    assert_equal "1380", find(".day-phone", visible: :all)["data-day-phone-window-value"]
    assert_selector ".phone-jump[aria-label='Summer time starts, 2:00 am became 3:00 am']", visible: :all
    ticks = Current.zones.day(spring).ticks
    assert_equal ticks.each_slice(2).map { it.first.label }, all(".phone-axis__label").map(&:text)
    assert_no_selector ".phone-axis__sup"
    assert_axis_labels_apart

    # Halfway through 23 hours is 11:30 elapsed, and the wall clock, an hour
    # ahead after 02:00, says half past noon.
    hover_phone_at(690)
    assert_selector "[data-day-phone-target=when]", text: /\A12:[23]\d pm\z/
    assert_nothing_overflows
  end

  test "on a phone the clocks going back is a 25-hour day" do
    autumn = Date.new(2026, 10, 25)
    flat_day(autumn)
    resize_to PHONE

    visit day_path(autumn)

    assert_equal "1500", find(".day-phone", visible: :all)["data-day-phone-window-value"]
    assert_selector ".phone-jump[aria-label='Summer time ends, 3:00 am became 2:00 am']", visible: :all
    ticks = Current.zones.day(autumn).ticks
    assert_operator all(".phone-axis__label").length, :<=, ticks.length
    assert_empty all(".phone-axis__label").map(&:text) - ticks.map(&:label)
    assert_axis_labels_apart
    hover_phone_at(750)
    assert_selector "[data-day-phone-target=when]", text: /\A\d+:\d\d (am|pm)\z/
    assert_nothing_overflows
  end

  test "on a phone a flight west is a 30-hour day with a minus-one tick, and the finger says which date" do
    @landed = Current.today - 6
    zone = ActiveSupport::TimeZone["America/New_York"]
    trip!("America/New_York", from: zone.parse("#{@landed} 20:00"),
                              to: ActiveSupport::TimeZone["Europe/Oslo"].parse("#{Current.today - 2} 00:00"))
    day = @landed + 1
    resize_to PHONE

    visit day_path(day)

    assert_equal "1800", find(".day-phone", visible: :all)["data-day-phone-window-value"]
    assert_selector ".phone-axis__sup", text: "−1"
    assert_axis_labels_apart
    assert_selector ".phone-jump", visible: :all
    # Past the marker the clock was on the date before, and the readout says so.
    hover_phone_at(180)
    assert_selector "[data-day-phone-target=when]", text: "· #{@landed.day} #{@landed.strftime('%b')}"
    assert_nothing_overflows
  end

  # There is no hover on a phone, so the badge is something a finger taps, and
  # what opens says what the desktop's card says on hover.
  test "on a phone tapping the badge on a flight day explains the jump" do
    @landed = Current.today - 6
    zone = ActiveSupport::TimeZone["America/New_York"]
    trip!("America/New_York", from: zone.parse("#{@landed} 20:00"),
                              to: ActiveSupport::TimeZone["Europe/Oslo"].parse("#{Current.today - 2} 00:00"))
    day = @landed + 1

    visit day_path(day)
    card = page.evaluate_script(<<~JS)
      (() => {
        const tip = document.querySelector("[data-day-jump-tip]")
        return { eyebrow: tip.querySelector(".chart-tip__eyebrow").textContent,
                 headline: tip.querySelector(".chart-tip__headline").textContent,
                 caption: tip.querySelector(".chart-tip__caption").textContent,
                 rows: [...tip.querySelectorAll(".chart-tip__metric")].map((row) => [...row.children].map((el) => el.textContent)) }
      })()
    JS

    resize_to PHONE
    visit day_path(day)
    find(".phone-jump").click

    assert_selector "dialog.dialog--detail[open]"
    within("dialog.dialog--detail") do
      assert_selector ".detail__eyebrow", text: /travel/i
      assert_selector ".detail__name", text: "New York time from here"
      assert_selector ".detail__name", text: card["headline"]
      assert_selector ".detail__when", text: card["caption"]
      assert_equal card["rows"], all(".detail__row").map { |row| row.all("span").map(&:text) }
      assert_selector ".detail__row", text: /This day\s*30 hours/
    end
  end

  test "on a phone tapping the badge on the day the clocks go forward says what happened" do
    spring = Date.new(2026, 3, 29)
    flat_day(spring)
    resize_to PHONE

    visit day_path(spring)
    find(".phone-jump").click

    within("dialog.dialog--detail") do
      assert_selector ".detail__eyebrow", text: /summer time/i
      assert_selector ".detail__name", text: "Summer time starts"
      assert_selector ".detail__when", text: "2:00 am became 3:00 am"
      assert_selector ".detail__row", text: /Clocks\s*forward 1 h/
      assert_selector ".detail__row", text: /This day\s*23 hours/
    end
  end

  # One offset from end to end is an ordinary day, so a whole day on a trip's
  # clock is drawn "so far", and its now is the trip city's.
  test "on a phone today on a trip's clock is drawn so far in that city's time" do
    tokyo = ActiveSupport::TimeZone["Asia/Tokyo"]
    trip!("Asia/Tokyo", from: tokyo.parse("#{Current.today - 1} 00:00"),
                        to: ActiveSupport::TimeZone["Europe/Oslo"].parse("#{Current.today + 2} 00:00"))
    # Today is now Tokyo's, and in the evening in Oslo that is already tomorrow,
    # a date the seed has no readings for. Write the ones it would have by now.
    flat_day(Current.today, through: Time.current)
    resize_to PHONE

    visit day_path(Current.today)

    cut = find(".day-phone", visible: :all)["data-day-phone-cut-value"].to_i
    window = find(".day-phone", visible: :all)["data-day-phone-window-value"].to_i
    now = Time.current.in_time_zone(tokyo)
    assert_in_delta now.hour * 60 + now.min, cut, 2, "now is Tokyo's now"
    assert_equal [ 1440, [ 360, (cut / 180 + 1) * 180 ].max ].min, window
    assert_selector ".day-pill", text: "Tokyo time"
    assert_no_selector ".phone-jump", visible: :all
    assert_selector ".phone-axis__label", text: "12 am"
    assert_selector ".phone-cursor__line:not([hidden])", visible: :all
    assert_nothing_overflows
  end

  private

  def assert_nothing_overflows
    wide = page.evaluate_script(
      "[document.documentElement, document.querySelector('.layout > .card')].map((el) => el.scrollWidth - el.clientWidth)"
    )
    assert wide.all? { it <= 0 }, "nothing should run past the card, overflow was #{wide}"
  end

  # A reading every five minutes from the date's first moment to its last,
  # all in range: enough to draw, nothing to distract. `through:` stops it there,
  # for a day that is still going on.
  def flat_day(date, through: nil)
    first, last = Current.zones.bounds(date)
    last = [ last, through ].compact.min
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
