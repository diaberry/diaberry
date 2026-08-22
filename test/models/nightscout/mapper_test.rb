require "test_helper"

class Nightscout::MapperTest < ActiveSupport::TestCase
  TZ = "Europe/Oslo".freeze

  def reading(document) = Nightscout::Mapper.reading(document, timezone: TZ)
  def treatment(document) = Nightscout::Mapper.treatment(document, timezone: TZ)

  test "an sgv entry becomes a reading, with the day taken in the user's timezone" do
    # 2026-08-18 22:30 UTC is already the 19th in Oslo
    row = reading("_id" => "abc", "date" => Time.utc(2026, 8, 18, 22, 30).to_f * 1000,
                  "sgv" => 142, "direction" => "Flat")

    assert_equal 142, row[:value_mgdl]
    assert_equal "Flat", row[:trend]
    assert_equal "abc", row[:source_uid]
    assert_equal Date.new(2026, 8, 19), row[:day]
  end

  test "entries without an sgv are skipped" do
    assert_nil reading("_id" => "cal", "date" => 1_000_000, "mbg" => 120)
    assert_nil reading("_id" => "cal", "date" => 1_000_000, "sgv" => nil)
  end

  test "an entry with an ISO dateString still lands" do
    row = reading("_id" => "iso", "dateString" => "2026-08-18T10:00:00Z", "sgv" => 100)

    assert_equal Time.utc(2026, 8, 18, 10), row[:measured_at]
  end

  # SPEC §5.6, one case per row of the mapping table.
  test "meal, correction, snack and combo boluses all map to bolus" do
    [ "Meal Bolus", "Bolus", "Correction Bolus", "Snack Bolus", "Combo Bolus" ].each do |event|
      row = treatment("_id" => event, "created_at" => "2026-08-18T08:00:00Z",
                      "eventType" => event, "insulin" => 6.5, "carbs" => 45)

      assert_equal "bolus", row[:kind], event
      assert_equal 6.5, row[:insulin]
      assert_equal 45.0, row[:carbs]
      assert_equal event, row[:label]
      assert_not row[:automatic]
    end
  end

  test "an SMB event maps to smb and counts as automated" do
    row = treatment("_id" => "s", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "SMB", "insulin" => 0.25)

    assert_equal "smb", row[:kind]
    assert row[:automatic]
  end

  test "a bolus flagged automatic or isSMB maps to smb" do
    flagged = treatment("_id" => "a", "created_at" => "2026-08-18T08:00:00Z",
                        "eventType" => "Bolus", "insulin" => 0.3, "automatic" => true)
    marked = treatment("_id" => "b", "created_at" => "2026-08-18T08:00:00Z",
                       "eventType" => "Bolus", "insulin" => 0.3, "isSMB" => true)

    assert_equal "smb", flagged[:kind]
    assert_equal "smb", marked[:kind]
  end

  test "a temp basal takes its rate from rate or absolute" do
    from_rate = treatment("_id" => "t1", "created_at" => "2026-08-18T08:00:00Z",
                          "eventType" => "Temp Basal", "rate" => 1.35, "duration" => 30)
    from_absolute = treatment("_id" => "t2", "created_at" => "2026-08-18T08:00:00Z",
                              "eventType" => "Temp Basal", "absolute" => 0.9, "duration" => 30)

    assert_equal "temp_basal", from_rate[:kind]
    assert_equal 1.35, from_rate[:rate]
    assert_equal 30.0, from_rate[:duration_min]
    assert_equal 0.9, from_absolute[:rate]
  end

  # Trio uploads every one of its micro-boluses as a plain "Correction Bolus"
  # with no isSMB flag. Read literally that is 40 manual corrections a day.
  test "a carb-free correction from a closed loop is that loop's own doing" do
    row = treatment("_id" => "smb", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Correction Bolus", "insulin" => 0.55,
                    "carbs" => 0, "enteredBy" => "Trio")

    assert_equal "smb", row[:kind]
    assert row[:automatic]
  end

  test "every closed-loop uploader is recognised, not just Trio" do
    %w[openaps Loop AAPS AndroidAPS Trio].each do |uploader|
      row = treatment("_id" => uploader, "created_at" => "2026-08-18T08:00:00Z",
                      "eventType" => "Correction Bolus", "insulin" => 0.4,
                      "enteredBy" => uploader)

      assert_equal "smb", row[:kind], uploader
    end
  end

  test "a meal bolus through the loop is still the person's own" do
    row = treatment("_id" => "meal", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Meal Bolus", "insulin" => 6.5, "carbs" => 45,
                    "enteredBy" => "Trio")

    assert_equal "bolus", row[:kind]
    assert_not row[:automatic]
  end

  # A closed loop caps its own doses at a couple of units, so a big one is a
  # person deciding to eat even when the loop delivered it.
  test "a large carb-free bolus through the loop is still the person's own" do
    row = treatment("_id" => "big", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Correction Bolus", "insulin" => 7.5,
                    "carbs" => 0, "enteredBy" => "Trio")

    assert_equal "bolus", row[:kind]
    assert_not row[:automatic]
  end

  test "the ceiling sits at three units" do
    under = treatment("_id" => "u", "created_at" => "2026-08-18T08:00:00Z",
                      "eventType" => "Correction Bolus", "insulin" => 3.0,
                      "carbs" => 0, "enteredBy" => "Trio")
    over = treatment("_id" => "o", "created_at" => "2026-08-18T08:00:00Z",
                     "eventType" => "Correction Bolus", "insulin" => 3.1,
                     "carbs" => 0, "enteredBy" => "Trio")

    assert_equal "smb", under[:kind]
    assert_equal "bolus", over[:kind]
  end

  test "a carb-free correction from a person stays manual" do
    row = treatment("_id" => "hand", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Correction Bolus", "insulin" => 2.0,
                    "enteredBy" => "Mia")

    assert_equal "bolus", row[:kind]
    assert_not row[:automatic]
  end

  test "a temp basal from a loop uploader is automated" do
    %w[openaps loop AAPS AndroidAPS Trio].each do |uploader|
      row = treatment("_id" => uploader, "created_at" => "2026-08-18T08:00:00Z",
                      "eventType" => "Temp Basal", "rate" => 1.0, "duration" => 30,
                      "enteredBy" => uploader)

      assert row[:automatic], "#{uploader} should read as automated"
    end
  end

  test "a temp basal entered by a person is not automated" do
    row = treatment("_id" => "manual", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Temp Basal", "rate" => 1.0, "duration" => 30,
                    "enteredBy" => "Mia")

    assert_not row[:automatic]
  end

  test "a carb correction carries grams only" do
    row = treatment("_id" => "c", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Carb Correction", "carbs" => 15)

    assert_equal "carbs", row[:kind]
    assert_equal 15.0, row[:carbs]
    assert_nil row[:insulin]
  end

  test "anything else carrying insulin is defensively a bolus" do
    row = treatment("_id" => "x", "created_at" => "2026-08-18T08:00:00Z",
                    "eventType" => "Something New", "insulin" => 2.0)

    assert_equal "bolus", row[:kind]
  end

  test "anything else is kept as other, with the document preserved" do
    document = { "_id" => "x", "created_at" => "2026-08-18T08:00:00Z",
                 "eventType" => "Sensor Start", "notes" => "new sensor" }
    row = treatment(document)

    assert_equal "other", row[:kind]
    assert_equal document, row[:raw]
  end

  test "a note becomes a note" do
    row = treatment("_id" => "n", "created_at" => "2026-08-18T08:00:00Z", "eventType" => "Note")

    assert_equal "note", row[:kind]
  end

  test "a profile document becomes a basal schedule in minutes from midnight" do
    row = Nightscout::Mapper.basal_profile(
      "_id" => "p1", "startDate" => "2026-01-01T00:00:00Z", "defaultProfile" => "Default",
      "store" => { "Default" => { "timezone" => TZ, "basal" => [
        { "time" => "00:00", "value" => 0.75 },
        { "time" => "06:30", "value" => 1.15 },
        { "timeAsSeconds" => 43_200, "value" => 0.9 }
      ] } }
    )

    assert_equal "p1", row[:source_uid]
    assert_equal [ { "minutes" => 0, "rate" => 0.75 },
                   { "minutes" => 390, "rate" => 1.15 },
                   { "minutes" => 720, "rate" => 0.9 } ], row[:schedule]
  end

  test "a profile with no basal array is skipped" do
    assert_nil Nightscout::Mapper.basal_profile("store" => { "Default" => {} })
  end
end
