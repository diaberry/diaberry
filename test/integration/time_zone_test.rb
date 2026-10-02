require "test_helper"

# Profile's "My time zone" and its window over HTTP (SPEC §8.8): the draft
# rides in the query string, a save writes the row and files the days it
# reaches, and every page's etag turns over.
class TimeZoneTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "Europe/Oslo")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 12)
    oslo = ActiveSupport::TimeZone["Europe/Oslo"]
    GlucoseReading.import((0...(10 * 24)).map do |hour|
      at = Time.utc(2026, 8, 10) + hour.hours
      { measured_at: at, value_mgdl: 120, source_uid: "h#{hour}", day: at.in_time_zone(oslo).to_date }
    end)
    GlucoseReading.distinct.pluck(:day).each { DayStat.recompute(it, user: @user) }
  end

  teardown { travel_back }

  test "the section shows home, and the window opens from its query string" do
    get profile_path
    assert_select ".tz-home__city", "Oslo"
    assert_select ".tz-home__line", "Your time zone · 2:00 pm"
    assert_select ".tz-window", count: 0

    get profile_path(tz: { mode: "new" })
    assert_select ".tz-window .dialog__head span", "Change time zone"
    assert_select "[data-controller=place-search][data-place-search-url-value*='__ZONE__']"

    get profile_path(tz: { zone: "Asia/Tokyo", city: "Tokyo", kind: "trip", a: "2026-08-12", b: "2026-08-16" })
    assert_select ".tz-city__name", "Tokyo"
    assert_select ".tz-kind--on .tz-kind__title", "I’m travelling"
    assert_select ".tz-window__summary", /\AFrom 12 to 16 Aug, Diaberry will show/
    assert_select ".tz-window__foot button:not([disabled])", "Save"
  end

  test "saving a trip files its days in Tokyo, and the day's etag turns over" do
    get day_path(Date.new(2026, 8, 13))
    etag = response.headers["ETag"]

    post zone_periods_path, params: { tz: { zone: "Asia/Tokyo", city: "Tokyo", kind: "trip",
                                            a: "2026-08-12", b: "2026-08-16" } }
    assert_redirected_to profile_path

    trip = ZonePeriod.trips.sole
    assert_equal [ "Tokyo", "Asia/Tokyo" ], [ trip.city, trip.zone ]
    assert_equal Date.new(2026, 8, 13), GlucoseReading.find_by!(measured_at: Time.utc(2026, 8, 12, 15)).day
    assert Zones::Verify.new(user: @user).run.clean?

    get day_path(Date.new(2026, 8, 13)), headers: { "HTTP_IF_NONE_MATCH" => etag }
    assert_response :success

    # Over by the 21st, so it is history.
    get profile_path(zone_history: 1)
    assert_select ".tz-moment__text", "Tokyo"
    assert_select ".tz-moment__out", "12–16 Aug · +7 h"
  end

  test "changing a trip's dates, and removing it with a confirm" do
    post zone_periods_path, params: { tz: { zone: "Asia/Tokyo", kind: "trip", a: "2026-08-12", b: "2026-08-16" } }
    trip = ZonePeriod.trips.sole

    patch zone_period_path(trip), params: { tz: { mode: "edit", id: trip.id, a: "2026-08-13", b: "2026-08-16" } }
    assert_equal Date.new(2026, 8, 13), trip.reload.starts_at.in_time_zone("Asia/Tokyo").to_date

    get profile_path(remove_zone: trip.id, zone_history: 1)
    assert_select ".tz-confirm", /\ARemove\? Those days go back to Oslo time\./

    delete zone_period_path(trip)
    assert_redirected_to profile_path
    assert_empty ZonePeriod.trips
    assert Zones::Verify.new(user: @user).run.clean?
  end

  test "a move, shown in the history, and undone" do
    post zone_periods_path, params: { tz: { zone: "Europe/London", kind: "move", a: "2026-08-14" } }
    assert_equal "Europe/London", @user.reload.timezone

    get profile_path(zone_history: 1)
    assert_select ".tz-home__city", "London"
    assert_select ".tz-moment__text", "Moved to London"
    assert_select ".tz-moment__out", "from Oslo"

    # Encrypted, so found in Ruby, never by a WHERE on the value (SPEC §3.23).
    delete zone_period_path(ZonePeriod.homes.to_a.find { it.zone == "Europe/London" })
    assert_equal "Europe/Oslo", @user.reload.timezone
    assert_equal 1, ZonePeriod.homes.count
    assert Zones::Verify.new(user: @user).run.clean?
  end

  # Save is only offered when the draft is ready; one that went stale under
  # it comes back with its problem rather than saving.
  test "a stale draft is refused with the problem in the window" do
    post zone_periods_path, params: { tz: { zone: "Asia/Tokyo", kind: "trip", a: "2026-08-12", b: "2026-08-16" } }
    post zone_periods_path, params: { tz: { zone: "America/New_York", kind: "trip", a: "2026-08-14", b: "2026-08-18" } }

    assert_response :unprocessable_entity
    assert_select ".tz-window__problem", "This overlaps your Tokyo trip, 12–16 Aug. Change that one first."
    assert_equal 1, ZonePeriod.trips.count
  end

  # D16: each reading in the clock that was on the wall, with that clock
  # named; and the periods themselves in the JSON, so `day` can be read back.
  test "the export writes a trip's readings in its time and says whose" do
    post zone_periods_path, params: { tz: { zone: "Asia/Tokyo", kind: "trip", a: "2026-08-12", at: "0", b: "2026-08-16", bt: "0" } }

    rows = csv_export("readings.csv", span: "all").lines.map(&:strip)
    assert_equal "date,time,glucose,unit,timezone,utc", rows.first
    # Arriving at the start of the 12th in Tokyo is 15:00 UTC on the 11th;
    # the hour before it is Oslo's 16:00, still at home. Back at the start
    # of the 16th in Oslo, Tokyo's 07:00: the times go back, as they did. The
    # last column is the instant itself, which no clock changes.
    assert_includes rows, "2026-08-12,00:00,6.7,mmol/L,Asia/Tokyo,2026-08-11T15:00:00Z"
    assert_includes rows, "2026-08-11,16:00,6.7,mmol/L,Europe/Oslo,2026-08-11T14:00:00Z"
    assert_equal [ "2026-08-16,06:00,6.7,mmol/L,Asia/Tokyo,2026-08-15T21:00:00Z",
                   "2026-08-16,00:00,6.7,mmol/L,Europe/Oslo,2026-08-15T22:00:00Z" ],
                 rows.each_cons(2).find { |a, b| a.include?(",Asia/Tokyo,") && b.include?(",Europe/Oslo,") }

    # The other files keep the same clock: one meal bolus in Tokyo, one at home.
    Treatment.import([
      { occurred_at: Time.utc(2026, 8, 12, 8), day: Date.new(2026, 8, 12), kind: "bolus",
        insulin: 5.0, carbs: 40.0, label: "Meal Bolus", source_uid: "trip-meal" },
      { occurred_at: Time.utc(2026, 8, 20, 8), day: Date.new(2026, 8, 20), kind: "bolus",
        insulin: 4.0, carbs: 30.0, label: "Meal Bolus", source_uid: "home-meal" }
    ])
    tokyo = "2026-08-12,17:00"
    oslo = "2026-08-20,10:00"
    assert_includes csv_export("treatments.csv", span: "all"), "#{tokyo},bolus,Meal Bolus,5,40,,,false,,,,mmol/L,,false,Asia/Tokyo,2026-08-12T08:00:00Z\n"
    assert_includes csv_export("insulin.csv", span: "all"), "#{tokyo},bolus,5,,,false,Asia/Tokyo,2026-08-12T08:00:00Z\n"
    assert_includes csv_export("carbs.csv", span: "all"), "#{tokyo},40,bolus,Asia/Tokyo,2026-08-12T08:00:00Z\n"
    assert_includes csv_export("carbs.csv", span: "all"), "#{oslo},30,bolus,Europe/Oslo,2026-08-20T08:00:00Z\n"

    zones = berry_records("zone_period")
    assert_equal [ [ "home", "Oslo", nil ], [ "trip", "Tokyo", "2026-08-11T15:00:00.000000Z" ] ],
                 zones.map { it.values_at("kind", "city", "starts_at") }
  end

  test "a report, and the builder, say how many days were on another clock" do
    post zone_periods_path, params: { tz: { zone: "Asia/Tokyo", kind: "trip", a: "2026-08-12", at: "0", b: "2026-08-16", bt: "0" } }

    get reports_path(length: 14)
    assert_select ".meta", "4 of these days are in Tokyo time."

    post reports_path, params: { length: 14, sections: { agp: "1" } }
    follow_redirect!
    assert_select ".report__zone-note", "4 of these days are in Tokyo time."
  end

  # The phone's drawing is placed by elapsed minute on the same Zones::Day, so a
  # day the clock changed on is drawn whole, with the same ticks and the same
  # badge as the desktop's (SPEC §8.3.7).
  test "the phone's drawing follows a trip: the flight day whole, a day away on its city's clock" do
    post zone_periods_path, params: { tz: { zone: "Asia/Tokyo", city: "Tokyo", kind: "trip",
                                            a: "2026-08-12", b: "2026-08-16" } }
    flight = Date.new(2026, 8, 12)
    away = Date.new(2026, 8, 14)

    get day_path(flight)
    assert_select ".day-phone .phone-jump", 1
    ticks = Current.zones.day(flight).ticks
    # The desktop labels every tick; the phone drops the ones that would touch
    # on the narrowest phone, and what it keeps is among the day's own.
    labels = css_select(".day-phone .phone-axis__label").map { it.text.strip }
    assert_operator labels.length, :<, ticks.length
    assert_empty labels - ticks.map(&:label)
    assert_equal ticks.first.label, labels.first

    get day_path(away)
    assert_select ".day-phone .phone-jump", 0
    assert_select ".day-pill", text: /Tokyo time/
    assert_select ".day-phone .phone-axis__label", text: "12 am"
    assert_select ".day-phone .phone-axis__label", 4
  end

  # The badge is tappable on a phone, with the words the desktop's hover card
  # is made of, and a run is placed by elapsed minute on the day's real length.
  test "on the day the clocks go forward the badge tells the story and a pill sits by elapsed minute" do
    spring = Date.new(2026, 3, 29)
    first, last = Current.zones.bounds(spring)
    GlucoseReading.import((first.to_i...last.to_i).step(3600).map do |epoch|
      { measured_at: Time.at(epoch).utc, value_mgdl: 110, source_uid: "spring2-#{epoch}", day: spring }
    end)
    Treatment.import([ { occurred_at: first + 10.hours, day: spring, kind: "override", label: "Walk",
                         duration_min: 60.0, source_uid: "spring-walk" } ])
    DayStat.recompute(spring, user: @user)

    get day_path(spring)

    badge = css_select(".day-phone .phone-jump").first
    assert_equal "Summer time", badge["data-detail-family"]
    assert_equal "Summer time starts", badge["data-detail-name"]
    assert_equal "2:00 am became 3:00 am", badge["data-detail-when"]
    assert_includes JSON.parse(badge["data-detail-rows"]), [ "This day", "23 hours" ]
    assert_equal css_select(".chart-tip--jump .chart-tip__headline").first.text, badge["data-detail-name"]
    assert_equal css_select(".chart-tip--jump .chart-tip__caption").first.text, badge["data-detail-when"]

    # Ten hours into a 23-hour day: elapsed, so 600 / 1380, not 600 / 1440.
    assert_select ".day-phone .phone-pill[x=?]", "#{(600 / 1380.0 * 100).round(2)}%"
    assert_select ".day-phone .phone-pill[width=?]", "#{(60 / 1380.0 * 100).round(2)}%"
  end

  test "the phone's drawing is whole on the day the clocks go forward" do
    spring = Date.new(2026, 3, 29)
    first, last = Current.zones.bounds(spring)
    GlucoseReading.import((first.to_i...last.to_i).step(3600).map do |epoch|
      { measured_at: Time.at(epoch).utc, value_mgdl: 110, source_uid: "spring-#{epoch}", day: spring }
    end)
    DayStat.recompute(spring, user: @user)

    get day_path(spring)

    assert_select ".day-phone .phone-jump", 1
    # 23 hours: the day's own ticks, the way Zones::Day#ticks has them (every
    # three hours, and so the 4 am the skipped hour moves the clock to), with
    # every second one dropped because eight would touch.
    ticks = Current.zones.day(spring).ticks
    assert_equal ticks.each_slice(2).map { it.first.label },
                 css_select(".day-phone .phone-axis__label").map { it.text.strip }
    assert_select ".day-phone .phone-axis__sup", 0
  end

  test "a place that is not a zone is not a place" do
    get profile_path(tz: { zone: "Atlantis/Central", city: "Atlantis" })
    assert_select ".tz-city", count: 0
    assert_select ".tz-search"
  end
end
