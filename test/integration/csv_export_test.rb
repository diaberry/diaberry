require "test_helper"
require "csv"

# What is inside the CSV download's zip (SPEC §8.8): four spreadsheets and a
# README, read back out of the archive the way a person's unzip would and
# parsed by a real CSV reader. The headers, the passkey and the streaming have
# their own tests (profile, fresh passkey, security, the PERF budget).
class CsvExportTest < ActionDispatch::IntegrationTest
  HEADERS = {
    "readings.csv" => "date,time,glucose,unit,timezone,utc",
    "treatments.csv" => "date,time,kind,label,insulin,carbs,rate,duration_min,automatic," \
                        "percentage,target_low,target_high,unit,timeshift_min,indefinite,timezone,utc",
    "insulin.csv" => "date,time,type,units,rate_u_per_h,duration_min,automatic,timezone,utc",
    "carbs.csv" => "date,time,grams,kind,timezone,utc"
  }.freeze

  setup do
    @user = create_user_with_passkey(timezone: "UTC")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 8, 21, 12)
    @uid = 0
  end

  teardown { travel_back }

  def treat(kind, at, **attributes)
    Treatment.import([ { occurred_at: at, day: at.to_date, kind: kind,
                         source_uid: "t#{@uid += 1}", **attributes } ])
  end

  def seed_readings(date, value: 120)
    midnight = date.in_time_zone("UTC").beginning_of_day
    GlucoseReading.import((0...1440).step(60).map { |minute|
      { measured_at: midnight + minute.minutes, value_mgdl: value,
        source_uid: "r-#{date}-#{minute}", day: date }
    })
  end

  # One file, parsed: an array of rows keyed by header.
  def sheet(name, span: "all")
    CSV.parse(csv_export(name, span: span), headers: true, row_sep: "\n").map(&:to_h)
  end

  test "the zip holds a README and the four spreadsheets, each with its header first" do
    post csv_export_path(span: "all"), params: { credential: passkey_proof }
    files = zip_entries(response.body)

    assert_equal %w[ README.txt readings.csv treatments.csv insulin.csv carbs.csv ], files.keys
    HEADERS.each { |name, header| assert_equal "#{header}\n", files[name].lines.first, name }
  end

  test "the README says what every column of every file is, in the reader's unit" do
    readme = csv_export("README.txt")

    HEADERS.each do |name, header|
      assert_includes readme, name
      header.split(",").each { |column| assert_includes readme, column, "#{name}: #{column}" }
    end
    assert_includes readme, "Glucose is in mmol/L"
    assert_no_match(/—/, readme, "no em dashes in what a person reads")

    @user.update!(units: "mgdl")
    assert_includes csv_export("README.txt"), "Glucose is in mg/dL"
  end

  # SPEC §5.6: a Meal Bolus is one row holding units and grams. It is two
  # facts, so it lands in insulin.csv and carbs.csv, and once in the whole log.
  test "a meal bolus is a row in treatments, insulin and carbs, and a carb entry only in two" do
    day = Time.utc(2026, 8, 20)
    treat("bolus", day + 7.5.hours, insulin: 6.0, carbs: 45.0, label: "Meal Bolus")
    treat("carbs", day + 10.hours, carbs: 15.0, label: "Carb Correction")
    treat("bolus", day + 12.hours, insulin: 1.5, label: "Correction Bolus")
    treat("smb", day + 12.hours + 5.minutes, insulin: 0.3, automatic: true, label: "SMB")
    # Some sources note the units a temp basal delivered; they are basal, not a dose.
    treat("temp_basal", day + 13.hours, rate: 1.2, duration_min: 30.0, insulin: 0.6, automatic: true,
                                        label: "Temp Basal")
    treat("note", day + 14.hours, label: "Swimming")
    treat("bolus", day + 15.hours, insulin: 0.0, carbs: 20.0, label: "Snack")
    treat("profile_basal", day + 16.hours, rate: 0.8, label: "Profile")

    treatments = sheet("treatments.csv")
    insulin = sheet("insulin.csv")
    carbs = sheet("carbs.csv")

    assert_equal %w[ bolus carbs bolus smb temp_basal note bolus profile_basal ], treatments.map { it["kind"] }
    assert_equal 1, treatments.count { it["label"] == "Meal Bolus" }
    meal = treatments.find { it["label"] == "Meal Bolus" }
    assert_equal [ "6", "45" ], meal.values_at("insulin", "carbs")

    # Doses and temp basals: a Meal Bolus once, with its units and not its grams.
    assert_equal %w[ bolus bolus smb temp_basal ], insulin.map { it["type"] }
    assert_equal %w[ 07:30 12:00 12:05 13:00 ], insulin.map { it["time"] }
    assert_equal [ "6", "1.5", "0.3", nil ], insulin.map { it["units"] }
    assert_equal [ nil, nil, nil, "1.2" ], insulin.map { it["rate_u_per_h"] }
    assert_equal [ nil, nil, nil, "30" ], insulin.map { it["duration_min"] }
    assert_equal %w[ false false true true ], insulin.map { it["automatic"] }
    assert_in_delta 7.8, insulin.sum { it["units"].to_f }, 0.0001, "summing units is the bolus total"
    assert_equal "0.6", treatments.find { it["kind"] == "temp_basal" }["insulin"], "the whole log keeps it"

    # Carbs: every row that carries grams, the Meal Bolus once, a zero-unit snack too.
    assert_equal %w[ 07:30 10:00 15:00 ], carbs.map { it["time"] }
    assert_equal [ "45", "15", "20" ], carbs.map { it["grams"] }
    assert_equal %w[ bolus carbs bolus ], carbs.map { it["kind"] }

    # A row nothing writes is still in the complete log, and never in the slices.
    assert_includes treatments.map { it["kind"] }, "profile_basal"
    assert_not_includes insulin.map { it["type"] }, "profile_basal"
  end

  # SPEC §3.7 / DayStat.recompute sums `carbs` over every treatment of a day,
  # meal boluses included, so the two totals must agree.
  test "carbs.csv adds up to the carbs the Diary shows for the same days" do
    [ 1, 2, 3 ].each do |back|
      date = Date.new(2026, 8, 21) - back
      at = date.in_time_zone("UTC").beginning_of_day
      seed_readings(date)
      treat("bolus", at + 8.hours, insulin: 4.0 + back, carbs: 30.0 + back, label: "Meal Bolus")
      treat("carbs", at + 11.hours, carbs: 12.5, label: "Carb Correction")
      treat("smb", at + 12.hours, insulin: 0.2, automatic: true)
      DayStat.recompute(date, user: @user)
    end

    grams = sheet("carbs.csv").sum { it["grams"].to_f }

    assert_operator grams, :>, 0
    assert_in_delta DayStat.sum(:carbs_g), grams, 0.0001
  end

  # The label kept is the app's event type: "Carb Correction" on every carb entry
  # from Trio, "Correction Bolus" or "Temp Basal" on its doses. `kind` and `type`
  # already say that, so the two slices leave it out and the complete log keeps it.
  test "only the complete log carries a label" do
    treat("carbs", Time.utc(2026, 8, 20, 10), carbs: 15.0, label: "Carb Correction")
    treat("bolus", Time.utc(2026, 8, 20, 11), insulin: 2.0, label: "Correction Bolus")

    assert_equal %w[ date time grams kind timezone utc ], sheet("carbs.csv").first.keys
    assert_equal %w[ date time type units rate_u_per_h duration_min automatic timezone utc ],
                 sheet("insulin.csv").first.keys
    assert_equal [ "Carb Correction", "Correction Bolus" ], sheet("treatments.csv").map { it["label"] }
  end

  test "the README says how smb and automatic are decided, with the limit the code uses" do
    readme = csv_export("README.txt")

    assert_includes readme, "How smb and automatic are decided"
    assert_includes readme, "Trio"
    assert_includes readme, "#{'%g' % Nightscout::Mapper::MAX_AUTOMATED_BOLUS_UNITS} units or less"
  end

  test "readings and targets come out in the reader's unit, and no target is an empty cell" do
    at = Time.utc(2026, 8, 20, 9)
    seed_readings(Date.new(2026, 8, 20), value: 180)
    treat("temp_target", at, target_low: 90.0, target_high: 108.0, duration_min: 60.0, label: "Exercise")
    treat("bolus", at + 1.hour, insulin: 1.0)

    target, bolus = sheet("treatments.csv")
    assert_equal [ "5.0", "6.0", "mmol/L" ], target.values_at("target_low", "target_high", "unit")
    assert_equal [ nil, nil, "mmol/L" ], bolus.values_at("target_low", "target_high", "unit")
    assert_equal [ "10.0", "mmol/L" ], sheet("readings.csv").first.values_at("glucose", "unit")

    @user.update!(units: "mgdl")
    target, = sheet("treatments.csv")
    assert_equal [ "90", "108", "mg/dL" ], target.values_at("target_low", "target_high", "unit")
    assert_equal [ "180", "mg/dL" ], sheet("readings.csv").first.values_at("glucose", "unit")
  end

  # The backfill imports newest-first, so ids run against time.
  test "every file is chronological though it was imported newest first, and one minute keeps its order" do
    [ 3, 5, 1 ].each do |back|
      at = Time.utc(2026, 8, 21) - back.days + 8.hours
      treat("bolus", at, insulin: 2.0, carbs: 20.0)
    end
    same_minute = Time.utc(2026, 8, 19, 12)
    treat("smb", same_minute, insulin: 0.2, automatic: true)
    treat("bolus", same_minute, insulin: 3.0)

    %w[ treatments.csv insulin.csv carbs.csv ].each do |name|
      utc = sheet(name).map { it["utc"] }
      assert_equal utc.sort, utc, name
    end
    # bolus sorts before smb by name; the file follows the order they were written.
    assert_equal %w[ smb bolus ], sheet("insulin.csv").select { it["utc"] == "2026-08-19T12:00:00Z" }.map { it["type"] }
  end

  test "free text cannot run as a formula, and commas, quotes and line breaks survive" do
    at = Time.utc(2026, 8, 20, 8)
    labels = [ %(=HYPERLINK("http://example.com","click")), "+1 hour", "-2 U", "@SUM(A1)",
               "\tTabbed", "\rReturned", %(Pizza, "large"\nextra cheese), "Frühstück, Ø" ]
    labels.each_with_index do |label, i|
      treat("bolus", at + i.minutes, insulin: 1.0, carbs: 10.0, label: label, timeshift_min: -60.0)
    end

    expected = labels.map { |label| label.match?(/\A[=+\-@\t\r]/) ? "'#{label}" : label }
    assert_equal expected, sheet("treatments.csv").map { it["label"] }

    # A negative number is a number, not text: no apostrophe in front of it.
    assert_equal [ "-60" ], sheet("treatments.csv").map { it["timeshift_min"] }.uniq
  end

  # Loop's presets carry a picture in the name (SPEC §5.6). The escapes keep
  # the picture out of this file too.
  test "pictures are left out of labels, and words and other alphabets are kept" do
    at = Time.utc(2026, 8, 20, 8)
    sent = [ "\u{1F319} Sleep", "Pre-meal \u{1F37D}\u{FE0F}", "\u{1F3C3}\u{200D}\u{2642}\u{FE0F} Run",
             "\u{1F1F3}\u{1F1F4} Oslo", "Fr\u00FChst\u00FCck \u00D8", "\u65E5\u672C\u8A9E" ]
    sent.each_with_index { |label, i| treat("bolus", at + i.minutes, insulin: 1.0, carbs: 10.0, label: label) }

    expected = [ "Sleep", "Pre-meal", "Run", "Oslo", "Fr\u00FChst\u00FCck \u00D8", "\u65E5\u672C\u8A9E" ]
    assert_equal expected, sheet("treatments.csv").map { it["label"] }
    assert_equal sent.first, Treatment.order(:occurred_at).first.label, "the app keeps the name it was sent"
  end

  test "the span holds in every file" do
    seed_readings(Date.new(2026, 8, 20))
    seed_readings(Date.new(2026, 2, 1))
    treat("bolus", Time.utc(2026, 8, 20, 8), insulin: 2.0, carbs: 20.0, label: "Recent")
    treat("bolus", Time.utc(2026, 2, 1, 8), insulin: 3.0, carbs: 30.0, label: "Old")

    assert_equal [ "Recent" ], sheet("treatments.csv", span: "14").map { it["label"] }, "treatments.csv, 14 days"
    assert_equal %w[ Old Recent ], sheet("treatments.csv", span: "all").map { it["label"] }, "treatments.csv, everything"
    assert_equal %w[ 2 ], sheet("insulin.csv", span: "14").map { it["units"] }, "insulin.csv, 14 days"
    assert_equal %w[ 3 2 ], sheet("insulin.csv", span: "all").map { it["units"] }, "insulin.csv, everything"
    assert_equal %w[ 20 ], sheet("carbs.csv", span: "14").map { it["grams"] }, "carbs.csv, 14 days"
    assert_equal %w[ 30 20 ], sheet("carbs.csv", span: "all").map { it["grams"] }, "carbs.csv, everything"
    assert_equal 24, sheet("readings.csv", span: "14").length
    assert_equal 48, sheet("readings.csv", span: "all").length
  end
end

# The hour the clocks go back happens twice: 01:30 reads the same on the wall
# both times, and only `utc` says which is which (SPEC §4.4, §8.8).
class CsvExportRepeatedHourTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user_with_passkey(timezone: "Europe/London")
    Current.user = @user
    sign_in_with_passkey
    travel_to Time.utc(2026, 10, 30, 12)
  end

  teardown { travel_back }

  test "two rows an hour apart that both read 01:30 are told apart by utc" do
    day = Date.new(2026, 10, 25)
    # London goes from 02:00 BST back to 01:00 GMT on the 25th: 00:30Z is the
    # first 01:30 and 01:30Z the second.
    [ Time.utc(2026, 10, 25, 0, 30), Time.utc(2026, 10, 25, 1, 30) ].each_with_index do |at, i|
      GlucoseReading.import([ { measured_at: at, value_mgdl: 120, source_uid: "r#{i}", day: day } ])
      Treatment.import([ { occurred_at: at, day: day, kind: "bolus", insulin: 1.0, carbs: 10.0,
                           source_uid: "t#{i}" } ])
    end

    { "readings.csv" => 5, "treatments.csv" => 16, "insulin.csv" => 8, "carbs.csv" => 5 }.each do |name, utc_at|
      rows = CSV.parse(csv_export(name, span: "all"), headers: false, row_sep: "\n").drop(1)

      assert_equal [ [ "2026-10-25", "01:30" ] ] * 2, rows.map { it.first(2) }, name
      assert_equal %w[ Europe/London ] * 2, rows.map { it[utc_at - 1] }, name
      assert_equal %w[ 2026-10-25T00:30:00Z 2026-10-25T01:30:00Z ], rows.map { it[utc_at] }, name
    end
  end
end
