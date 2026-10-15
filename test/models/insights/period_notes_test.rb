require "test_helper"

# The trips and Therapy changes inside a period, as the clauses the summary card
# joins into one grey line (SPEC §8.4.1). The window is 8 to 21 Aug 2026, so
# the edges are the 8th and the 21st.
class Insights::PeriodNotesTest < ActiveSupport::TestCase
  TODAY = Date.new(2026, 8, 21)
  OSLO = ActiveSupport::TimeZone["Europe/Oslo"]
  TOKYO = ActiveSupport::TimeZone["Asia/Tokyo"]

  setup do
    Current.user = create_user(timezone: "Europe/Oslo")
    @sheet = Therapy::Sheet.create!(aid_app: "trio", started_on: Date.new(2026, 8, 1))
  end

  teardown { Current.reset }

  def window(today: TODAY, end_date: TODAY) = Window.new(end_date: end_date, days: 14, today: today)

  def notes(**options) = Insights::PeriodNotes.new(window(**options), zones: Current.zones)

  def trip(city, from, to, zone: "Europe/London")
    clock = ActiveSupport::TimeZone[zone]
    ZonePeriod.create!(kind: "trip", zone: zone, city: city, starts_at: clock.parse("#{from} 08:00"),
                       ends_at: clock.parse("#{to} 20:00"))
  end

  def change(day, kind: "change", key: "basal/rates", name: "Basal rates")
    @sheet.entries.create!(kind: kind, setting_key: key, setting_name: name, changed_on: Date.parse(day))
  end

  # ---- trips ------------------------------------------------------------

  test "a trip inside the period is one clause with the city and the dates" do
    trip("London", "2026-08-10", "2026-08-14")

    assert_equal [ "a trip to London (10–14 Aug)" ], notes.clauses
  end

  test "a trip that began before the period and ends inside it counts, with its whole dates" do
    trip("London", "2026-08-03", "2026-08-09")

    assert_equal [ "a trip to London (3–9 Aug)" ], notes.clauses
  end

  test "a trip that begins inside the period and ends after it counts too" do
    trip("London", "2026-08-19", "2026-08-25")

    assert_equal [ "a trip to London (19–25 Aug)" ], notes.clauses
  end

  test "a trip that ended the day before the period began does not count" do
    trip("London", "2026-08-02", "2026-08-07")

    assert_empty notes.clauses
  end

  test "a trip that began the day after the period ended does not count" do
    trip("London", "2026-08-22", "2026-08-25")

    assert_empty notes.clauses
  end

  test "a trip that ends on the first day of the period counts" do
    trip("London", "2026-08-04", "2026-08-08")

    assert_equal 1, notes.trips.length
  end

  test "two trips are one clause, with a count in words and the dates they span" do
    trip("London", "2026-08-10", "2026-08-12")
    trip("Tokyo", "2026-08-15", "2026-08-19", zone: "Asia/Tokyo")

    assert_equal [ "two trips (10–19 Aug)" ], notes.clauses
  end

  test "thirteen trips are written in digits" do
    (8..20).each { |day| trip("London", "2026-08-#{format('%02d', day)}", "2026-08-#{format('%02d', day)}") }

    assert_equal [ "13 trips (8–20 Aug)" ], notes.clauses
  end

  # A flight that crosses the date line: the trip's days are the arrival on
  # the clock there and the return on the clock at home, as the time zone
  # screen writes them.
  test "a trip's dates are the arrival on its clock and the return on the home clock" do
    ZonePeriod.create!(kind: "trip", zone: "Asia/Tokyo", city: "Tokyo",
                       starts_at: TOKYO.parse("2026-08-10 07:00"), ends_at: OSLO.parse("2026-08-14 00:30"))

    assert_equal [ "a trip to Tokyo (10–14 Aug)" ], notes.clauses
  end

  # ---- Therapy changes ---------------------------------------------------

  test "one change names its setting and its day" do
    change("2026-08-12")

    assert_equal [ "a change to Basal rates on 12 Aug" ], notes.clauses
  end

  test "a change on the first day and one on the last day of the period both count" do
    change("2026-08-08")
    change("2026-08-21", key: "algo/dia", name: "Duration of Insulin Action")

    assert_equal 2, notes.therapy_changes.length
    assert_equal [ "two Therapy changes (8–21 Aug)" ], notes.clauses
  end

  test "a change the day before the period and one the day after do not count" do
    change("2026-08-07")
    change("2026-08-22")

    assert_empty notes.clauses
  end

  test "writing a value down for the first time is recording, not changing" do
    change("2026-08-12", kind: "written_down")
    change("2026-08-12", kind: "origin", key: nil, name: nil)
    change("2026-08-12", kind: "kept_defaults")

    assert_empty notes.clauses
  end

  test "switching app counts, and says which two" do
    change("2026-08-12", kind: "app_switched", key: nil, name: "Switched from Trio to Loop")

    assert_equal [ "a switch from Trio to Loop on 12 Aug" ], notes.clauses
  end

  test "a switch whose line cannot be read is still said, without the names" do
    change("2026-08-12", kind: "app_switched", key: nil, name: "Something else")

    assert_equal [ "a switch of app on 12 Aug" ], notes.clauses
  end

  test "three changes are a count and the days they span" do
    change("2026-08-10")
    change("2026-08-12", key: "algo/dia", name: "Duration of Insulin Action")
    change("2026-08-12", key: "algo/isf", name: "Insulin sensitivity")

    assert_equal [ "three Therapy changes (10–12 Aug)" ], notes.clauses
  end

  test "two changes on one day read as one day" do
    change("2026-08-12")
    change("2026-08-12", key: "algo/dia", name: "Duration of Insulin Action")

    assert_equal [ "two Therapy changes (12 Aug)" ], notes.clauses
  end

  # ---- both, and neither -------------------------------------------------

  test "a trip and a change are two clauses, trips first" do
    change("2026-08-18")
    trip("London", "2026-08-10", "2026-08-14")

    assert_equal [ "a trip to London (10–14 Aug)", "a change to Basal rates on 18 Aug" ], notes.clauses
  end

  test "nothing at all is an empty array" do
    assert_equal [], notes.clauses
  end

  test "the year appears only when it is not this year" do
    change("2026-08-12")
    trip("London", "2026-08-10", "2026-08-14")

    later = notes(today: Date.new(2027, 1, 5))

    assert_equal [ "a trip to London (10–14 Aug 2026)", "a change to Basal rates on 12 Aug 2026" ], later.clauses
  end

  # ---- the shorter forms: dates alone, counts alone ------------------------

  test "the dates form drops the names and keeps the days" do
    trip("London", "2026-08-10", "2026-08-14")
    change("2026-08-18")

    assert_equal [ "a trip (10–14 Aug)", "a Therapy change (18 Aug)" ], notes.clauses(:dates)
  end

  test "the dates form counts trips and changes in words, and digits past twelve" do
    trip("London", "2026-08-10", "2026-08-12")
    trip("Tokyo", "2026-08-15", "2026-08-19", zone: "Asia/Tokyo")
    change("2026-08-10")
    change("2026-08-12", key: "algo/dia", name: "Duration of Insulin Action")

    assert_equal [ "two trips (10–19 Aug)", "two Therapy changes (10–12 Aug)" ], notes.clauses(:dates)
  end

  test "two changes on one day are one date in the dates form" do
    change("2026-08-12")
    change("2026-08-12", key: "algo/dia", name: "Duration of Insulin Action")

    assert_equal [ "two Therapy changes (12 Aug)" ], notes.clauses(:dates)
  end

  test "a switch of app is a Therapy change in the shorter forms" do
    change("2026-08-12", kind: "app_switched", key: nil, name: "Switched from Trio to Loop")

    assert_equal [ "a switch from Trio to Loop on 12 Aug" ], notes.clauses(:full)
    assert_equal [ "a Therapy change (12 Aug)" ], notes.clauses(:dates)
    assert_equal [ "a Therapy change" ], notes.clauses(:counts)
  end

  test "the counts form is only how many" do
    trip("London", "2026-08-10", "2026-08-12")
    change("2026-08-10")

    assert_equal [ "a trip", "a Therapy change" ], notes.clauses(:counts)

    trip("Tokyo", "2026-08-15", "2026-08-19", zone: "Asia/Tokyo")
    change("2026-08-12", key: "algo/dia", name: "Duration of Insulin Action")
    change("2026-08-13", key: "algo/isf", name: "Insulin sensitivity")

    assert_equal [ "two trips", "three Therapy changes" ], notes.clauses(:counts)
  end

  test "thirteen trips are digits in the counts form too" do
    (8..20).each { |day| trip("London", "2026-08-#{format('%02d', day)}", "2026-08-#{format('%02d', day)}") }

    assert_equal [ "13 trips" ], notes.clauses(:counts)
    assert_equal [ "13 trips (8–20 Aug)" ], notes.clauses(:dates)
  end

  test "no argument is the full form, and every form of nothing is nothing" do
    assert_equal [ :full, :dates, :counts ], Insights::PeriodNotes::FORMS
    Insights::PeriodNotes::FORMS.each { assert_equal [], notes.clauses(it), it.to_s }

    trip("London", "2026-08-10", "2026-08-14")

    assert_equal notes.clauses(:full), notes.clauses
  end
end
